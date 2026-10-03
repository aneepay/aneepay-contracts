// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { Initializable } from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import { IERC3009 } from "./interfaces/IERC3009.sol";

/**
 * @title Polygon X402 Gateway
 * @notice Per-merchant EIP-1167 clone: accepts x402 payments in a single whitelisted token,
 *         withholds a 0.5% fee and transfers the net amount to the merchant.
 * @dev Deployed as an implementation and cloned by the factory (CREATE2, salt = accountId).
 *      Supports two settlement paths: EIP-3009 (`processPaymentWithAuthorization`) and
 *      EIP-2612/DAI permit (`settleWithPermit`, arbitrary permit calldata).
 *      The fee and token are fixed by the factory when the clone is initialized.
 */
contract PolygonX402Gateway is Initializable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;

    /// @notice Protocol fee in basis points (0.5% = 50 bps).
    uint256 public constant FEE_BASIS_POINTS = 50;

    /// @notice Basis points divisor (100% = 10000 bps).
    uint256 public constant BASIS_POINTS_DIVISOR = 10000;

    /// @notice Merchant receiving the net amount.
    address public merchant;

    /// @notice Protocol fee recipient.
    address public feeRecipient;

    /// @notice Operator (facilitator) allowed to initiate settlements.
    address public operator;

    /// @notice Factory that created the clone.
    address public factory;

    /// @notice Whitelisted ERC-20 settlement token.
    address public token;

    /**
     * @notice Emitted on a successful settlement.
     * @dev Signature matches `PolygonStandardPayment.PaymentProcessed`
     *      so the listener/webhooks can be reused.
     */
    event PaymentProcessed(
        uint128 indexed operationId,
        address payer,
        address recipient,
        address token,
        uint256 totalAmount,
        uint256 feeAmount,
        uint256 netAmount
    );

    /// @notice Emitted when the fee recipient changes.
    event FeeRecipientUpdated(address indexed previousRecipient, address indexed newRecipient);

    /// @notice Emitted when tokens are recovered to the owner (operator).
    event TokensRecovered(address indexed token, uint256 amount);

    /// @notice Zero address in initialization arguments.
    error InvalidAddress();

    /// @notice Payment amount is zero.
    error InvalidAmount();

    /// @notice Caller is not the operator.
    error Unauthorized();

    /// @notice Signature has an invalid length (65 bytes expected).
    error InvalidSignatureLength();

    /// @notice The permit call failed.
    error PermitFailed();

    /// @notice Native token (POL) is not accepted.
    error NativeTokenNotAccepted();

    /**
     * @notice Prevents direct initialization of the implementation contract.
     * @dev Clones are initialized by the factory via `initialize`.
     */
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initializes the clone (called by the factory on creation).
     * @param _merchant Merchant receiving the net amount.
     * @param _feeRecipient Protocol fee recipient.
     * @param _operator Facilitator operator.
     * @param _token Whitelisted settlement token.
     * @param _factory Factory address.
     */
    function initialize(address _merchant, address _feeRecipient, address _operator, address _token, address _factory)
        external
        initializer
    {
        if (_merchant == address(0) || _feeRecipient == address(0) || _operator == address(0)) revert InvalidAddress();
        if (_token == address(0) || _factory == address(0)) revert InvalidAddress();
        merchant = _merchant;
        feeRecipient = _feeRecipient;
        operator = _operator;
        token = _token;
        factory = _factory;
    }

    /**
     * @notice Restricts the call to the operator.
     */
    modifier onlyOperator() {
        if (msg.sender != operator) revert Unauthorized();
        _;
    }

    /**
     * @notice Settlement via the payer's EIP-3009 authorization.
     * @dev The token is transferred from `from` to the clone, then distributed.
     * @param operationId Operation identifier (external tracking).
     * @param from Payer and authorization signer.
     * @param value Amount (atomic units), including the fee.
     * @param validAfter Lower bound of the validity window.
     * @param validBefore Upper bound of the validity window.
     * @param nonce One-time authorization nonce.
     * @param signature EIP-712 signature (65 bytes, v=27/28).
     * @return success Always `true` on success.
     * @custom:access onlyOperator
     * @custom:security nonReentrant, whenNotPaused
     */
    function processPaymentWithAuthorization(
        uint128 operationId,
        address from,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        bytes calldata signature
    ) external onlyOperator whenNotPaused nonReentrant returns (bool) {
        if (from == address(0)) revert InvalidAddress();
        if (value == 0) revert InvalidAmount();

        (uint8 v, bytes32 r, bytes32 s) = _splitSignature(signature);

        IERC3009(token).transferWithAuthorization(from, address(this), value, validAfter, validBefore, nonce, v, r, s);

        return _distribute(operationId, from, value);
    }

    /**
     * @notice Settlement via a permit signature of arbitrary format.
     * @dev `permitData` is the encoded permit call on the token (EIP-2612 USDC or DAI permit).
     *      After `permitData` is called, funds are transferred via `transferFrom`.
     * @param operationId Operation identifier (external tracking).
     * @param from Payer (owner in the permit).
     * @param value Amount (atomic units), including the fee.
     * @param permitData Calldata of the permit call on the token.
     * @return success Always `true` on success.
     * @custom:access onlyOperator
     * @custom:security nonReentrant, whenNotPaused
     */
    function settleWithPermit(uint128 operationId, address from, uint256 value, bytes calldata permitData)
        external
        onlyOperator
        whenNotPaused
        nonReentrant
        returns (bool)
    {
        if (from == address(0)) revert InvalidAddress();
        if (value == 0) revert InvalidAmount();

        (bool ok,) = token.call(permitData);
        if (!ok) revert PermitFailed();

        IERC20(token).safeTransferFrom(from, address(this), value);

        return _distribute(operationId, from, value);
    }

    /**
     * @notice Splits the amount into fee and net and distributes the funds.
     * @param operationId Operation identifier.
     * @param payer Payer (for the event).
     * @param value Amount (atomic units).
     * @return success Always `true`.
     */
    function _distribute(uint128 operationId, address payer, uint256 value) internal returns (bool) {
        (uint256 feeAmount, uint256 netAmount) = _calculateFee(value);

        if (feeAmount > 0 && feeRecipient != address(0)) {
            IERC20(token).safeTransfer(feeRecipient, feeAmount);
        }
        IERC20(token).safeTransfer(merchant, netAmount);

        emit PaymentProcessed(operationId, payer, merchant, token, value, feeAmount, netAmount);

        return true;
    }

    /**
     * @notice Computes the 0.5% fee, handling rounding down to zero.
     * @param amount Payment amount.
     * @return feeAmount Protocol fee.
     * @return netAmount Amount payable to the merchant.
     */
    function _calculateFee(uint256 amount) internal pure returns (uint256 feeAmount, uint256 netAmount) {
        feeAmount = (amount * FEE_BASIS_POINTS) / BASIS_POINTS_DIVISOR;
        netAmount = (feeAmount == 0) ? amount : amount - feeAmount;
    }

    /**
     * @notice Splits a 65-byte signature into the v, r, s components.
     * @param signature Signature (r || s || v).
     * @return v The v component.
     * @return r The r component.
     * @return s The s component.
     */
    function _splitSignature(bytes calldata signature) internal pure returns (uint8 v, bytes32 r, bytes32 s) {
        if (signature.length != 65) revert InvalidSignatureLength();
        assembly {
            r := calldataload(signature.offset)
            s := calldataload(add(signature.offset, 32))
            v := byte(0, calldataload(add(signature.offset, 64)))
        }
    }

    /**
     * @notice Changes the protocol fee recipient.
     * @param newRecipient New recipient.
     * @custom:access onlyOperator
     */
    function setFeeRecipient(address newRecipient) external onlyOperator {
        if (newRecipient == address(0)) revert InvalidAddress();
        address previousRecipient = feeRecipient;
        feeRecipient = newRecipient;
        emit FeeRecipientUpdated(previousRecipient, newRecipient);
    }

    /**
     * @notice Pauses settlements.
     * @custom:access onlyOperator
     */
    function pause() external onlyOperator {
        _pause();
    }

    /**
     * @notice Resumes settlements.
     * @custom:access onlyOperator
     */
    function unpause() external onlyOperator {
        _unpause();
    }

    /**
     * @notice Recovers tokens stuck on the clone.
     * @param tokenAddress Token address.
     * @param amount Token amount.
     * @custom:access onlyOperator
     */
    function recoverTokens(address tokenAddress, uint256 amount) external onlyOperator {
        IERC20(tokenAddress).safeTransfer(operator, amount);
        emit TokensRecovered(tokenAddress, amount);
    }

    /**
     * @notice Preview of the fee breakdown for an amount.
     * @param amount Payment amount.
     * @return feeAmount Protocol fee.
     * @return netAmount Amount payable to the merchant.
     */
    function calculateAmounts(uint256 amount) external pure returns (uint256 feeAmount, uint256 netAmount) {
        return _calculateFee(amount);
    }

    receive() external payable {
        revert NativeTokenNotAccepted();
    }
}

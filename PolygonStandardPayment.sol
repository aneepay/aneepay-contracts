// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title Polygon Standard Payment
 * @author Your Organization
 * @notice Polygon payment processor with 0.5% fee for ANY ERC20 token
 * @dev This contract enables secure ERC20 token transfers with automated fee calculation
 * and distribution. Supports any ERC20-compliant token without whitelist requirements.
 * Security features: ReentrancyGuard, Pausable, SafeERC20, Ownable access control.
 */
contract PolygonStandardPayment is Ownable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;

    /// @notice Address receiving protocol fees
    address public feeRecipient;

    /// @notice Fee rate in basis points (0.5% = 50 bps)
    uint256 public constant FEE_BASIS_POINTS = 50;

    /// @notice Divisor for basis point calculations (100% = 10000 bps)
    uint256 public constant BASIS_POINTS_DIVISOR = 10000;

    /**
     * @notice Emitted when a payment is successfully processed
     * @param operationId Unique identifier for the operation (external tracking)
     * @param payer Address initiating the payment
     * @param recipient Address receiving the net amount
     * @param token Contract address of the ERC20 token used
     * @param totalAmount Total amount transferred from payer
     * @param feeAmount Protocol fee deducted (0.5% of total)
     * @param netAmount Amount received by recipient (total - fee)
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

    /**
     * @notice Emitted when fee recipient address is updated
     * @param previousRecipient Previous fee collection address
     * @param newRecipient New fee collection address
     */
    event FeeRecipientUpdated(
        address indexed previousRecipient,
        address indexed newRecipient
    );

    /**
     * @notice Emitted when owner recovers stuck ERC20 tokens
     * @param token Address of the recovered token contract
     * @param amount Quantity of tokens recovered
     */
    event TokensRecovered(address indexed token, uint256 amount);

    /**
     * @notice Emitted when owner recovers native POL from contract
     * @param amount Quantity of POL recovered (in wei)
     */
    event POLRecovered(uint256 amount);

    /// @notice Input amount is zero or insufficient for fee calculation
    error InvalidAmount();

    /// @notice Recipient address is zero address
    error InvalidRecipient();

    /// @notice Generic invalid address provided (zero address check failed)
    error InvalidAddress();

    /// @notice ERC20 transfer operation failed
    error TransferFailed();

    /// @notice No native POL balance available for recovery
    error NoPOLToRecover();

    /// @notice Native token (POL/ETH) transfer failed
    error ETHTransferFailed();

    /// @notice Native token (POL/ETH) not accepted via receive()
    error NativeTokenNotAccepted();

    /**
     * @notice Initializes the contract with fee recipient
     * @param _feeRecipient Address to receive protocol fees
     * @dev Sets msg.sender as owner via Ownable constructor
     * @custom:throws InvalidAddress if _feeRecipient is zero address
     */
    constructor(address _feeRecipient) Ownable(msg.sender) {
        if (_feeRecipient == address(0)) revert InvalidAddress();
        feeRecipient = _feeRecipient;
    }

    /**
     * @notice Internal fee calculation with edge case handling
     * @dev Handles case where fee rounds to zero (small amounts)
     * @param amount Total payment amount to calculate fees for
     * @return feeAmount Calculated protocol fee (0.5%)
     * @return netAmount Amount remaining after fee deduction
     */
    function _calculateFee(
        uint256 amount
    ) internal pure returns (uint256 feeAmount, uint256 netAmount) {
        feeAmount = (amount * FEE_BASIS_POINTS) / BASIS_POINTS_DIVISOR;
        netAmount = (feeAmount == 0) ? amount : amount - feeAmount;
        return (feeAmount, netAmount);
    }

    /**
     * @notice Processes ERC20 payment with 0.5% protocol fee
     * @dev Workflow: 1) Transfer full amount to contract, 2) Send fee to feeRecipient,
     * 3) Forward net amount to recipient. Handles edge case where fee rounds to zero.
     * @param operationId Unique external identifier for transaction tracking
     * @param token ERC20 token contract address
     * @param amount Total payment amount (includes fee)
     * @param recipient Final beneficiary of net amount
     * @return success Boolean indicating successful completion
     * @custom:throws InvalidAmount if amount is zero
     * @custom:throws InvalidRecipient if recipient is zero address
     * @custom:throws InvalidAddress if token is zero address
     * @custom:throws TransferFailed if any ERC20 transfer reverts
     * @custom:security nonReentrant
     * @custom:security whenNotPaused
     */
    function processPayment(
        uint128 operationId,
        address token,
        uint256 amount,
        address recipient
    ) external whenNotPaused nonReentrant returns (bool) {
        if (amount == 0) revert InvalidAmount();
        if (recipient == address(0)) revert InvalidRecipient();
        if (token == address(0)) revert InvalidAddress();

        (uint256 feeAmount, uint256 netAmount) = _calculateFee(amount);

        IERC20 paymentToken = IERC20(token);

        paymentToken.safeTransferFrom(msg.sender, address(this), amount);

        if (feeAmount > 0 && feeRecipient != address(0)) {
            paymentToken.safeTransfer(feeRecipient, feeAmount);
        }

        paymentToken.safeTransfer(recipient, netAmount);

        emit PaymentProcessed(
            operationId,
            msg.sender,
            recipient,
            token,
            amount,
            feeAmount,
            netAmount
        );

        return true;
    }

    /**
     * @notice Updates the fee recipient address
     * @dev Only callable by contract owner. Emits FeeRecipientUpdated event.
     * @param newRecipient New address to receive protocol fees
     * @custom:throws InvalidAddress if newRecipient is zero address
     * @custom:access onlyOwner
     */
    function setFeeRecipient(address newRecipient) external onlyOwner {
        if (newRecipient == address(0)) revert InvalidAddress();
        address previousRecipient = feeRecipient;
        feeRecipient = newRecipient;
        emit FeeRecipientUpdated(previousRecipient, newRecipient);
    }

    /**
     * @notice Recovers accidentally sent ERC20 tokens
     * @dev Since this is a universal processor without a "primary" token,
     * owner can recover any ERC20 to prevent stuck funds. Use with caution.
     * @param token ERC20 token contract address to recover
     * @param amount Quantity of tokens to withdraw
     * @custom:access onlyOwner
     */
    function recoverTokens(address token, uint256 amount) external onlyOwner {
        IERC20(token).safeTransfer(owner(), amount);
        emit TokensRecovered(token, amount);
    }

    /**
     * @notice Recovers native POL accidentally sent to contract
     * @dev Contract is not designed to hold native tokens. Recovery function
     * allows withdrawal of any POL sent via selfdestruct or transfer.
     * @custom:throws NoPOLToRecover if contract balance is zero
     * @custom:throws ETHTransferFailed if transfer to owner fails
     * @custom:access onlyOwner
     */
    function recoverPOL() external onlyOwner {
        uint256 balance = address(this).balance;
        if (balance == 0) revert NoPOLToRecover();

        (bool success, ) = owner().call{value: balance}("");
        if (!success) revert ETHTransferFailed();

        emit POLRecovered(balance);
    }

    /**
     * @notice Pauses all payment processing
     * @dev Emergency circuit breaker. Prevents new processPayment calls.
     * @custom:access onlyOwner
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @notice Resumes payment processing
     * @dev Lifts emergency pause state.
     * @custom:access onlyOwner
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @notice Calculates fee breakdown for a given amount
     * @dev Pure function for off-chain preview. Uses internal _calculateFee.
     * @param amount Total payment amount to calculate fees for
     * @return feeAmount Calculated protocol fee (0.5%)
     * @return netAmount Amount remaining after fee deduction
     */
    function calculateAmounts(
        uint256 amount
    ) external pure returns (uint256 feeAmount, uint256 netAmount) {
        return _calculateFee(amount);
    }

    receive() external payable {
        revert NativeTokenNotAccepted();
    }
}

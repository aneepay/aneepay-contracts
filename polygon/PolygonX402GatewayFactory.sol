// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Clones } from "@openzeppelin/contracts/proxy/Clones.sol";

import { PolygonX402Gateway } from "./PolygonX402Gateway.sol";

/**
 * @title Polygon X402 Gateway Factory
 * @notice Factory of per-merchant gateway clones (EIP-1167, CREATE2, salt = accountId).
 * @dev Stores the implementation and the single whitelisted settlement token.
 *      Only the operator can create and configure clones (protection against front-running
 *      during initialization by the merchant).
 */
contract PolygonX402GatewayFactory is Ownable {
    /// @notice Address of the `PolygonX402Gateway` implementation.
    address public immutable implementation;

    /// @notice Facilitator operator; also the operator in the clones.
    address public operator;

    /// @notice Protocol fee recipient in all clones.
    address public feeRecipient;

    /// @notice Whitelisted settlement token (shared by all clones of the factory).
    address public token;

    /// @notice Whether a clone was created by this address.
    mapping(address => bool) public isClone;

    /// @notice Emitted when a clone is created.
    event CloneCreated(uint256 indexed accountId, address indexed clone, address indexed merchant);

    /// @notice Emitted when the operator changes.
    event OperatorUpdated(address indexed operator);

    /// @notice Emitted when the fee recipient changes.
    event FeeRecipientUpdated(address indexed feeRecipient);

    /// @notice Emitted when the whitelisted token changes.
    event TokenUpdated(address indexed token);

    /// @notice Zero address in arguments.
    error InvalidAddress();

    /// @notice Caller is not the operator.
    error Unauthorized();

    /**
     * @notice Creates the factory.
     * @param _implementation Gateway implementation address.
     * @param _operator Facilitator operator.
     * @param _feeRecipient Protocol fee recipient.
     * @param _token Whitelisted settlement token.
     */
    constructor(address _implementation, address _operator, address _feeRecipient, address _token) Ownable(msg.sender) {
        if (_implementation == address(0) || _operator == address(0)) revert InvalidAddress();
        if (_feeRecipient == address(0) || _token == address(0)) revert InvalidAddress();
        implementation = _implementation;
        operator = _operator;
        feeRecipient = _feeRecipient;
        token = _token;
    }

    /**
     * @notice Restricts the call to the operator.
     */
    modifier onlyOperator() {
        if (msg.sender != operator) revert Unauthorized();
        _;
    }

    /**
     * @notice Creates and initializes a clone for an account.
     * @param accountId Account identifier (used as the CREATE2 salt).
     * @param merchant Merchant receiving the net amount.
     * @return clone Address of the created clone.
     * @custom:access onlyOperator
     */
    function createCloneFor(uint256 accountId, address merchant) external onlyOperator returns (address clone) {
        if (merchant == address(0)) revert InvalidAddress();

        clone = Clones.cloneDeterministic(implementation, bytes32(accountId));
        PolygonX402Gateway(payable(clone)).initialize(merchant, feeRecipient, operator, token, address(this));
        isClone[clone] = true;

        emit CloneCreated(accountId, clone, merchant);
    }

    /**
     * @notice Predicts the clone address for an account.
     * @param accountId Account identifier.
     * @return Expected clone address.
     */
    function predictClone(uint256 accountId) external view returns (address) {
        return Clones.predictDeterministicAddress(implementation, bytes32(accountId));
    }

    /**
     * @notice Changes the factory operator.
     * @param newOperator New operator.
     * @custom:access onlyOwner
     */
    function setOperator(address newOperator) external onlyOwner {
        if (newOperator == address(0)) revert InvalidAddress();
        operator = newOperator;
        emit OperatorUpdated(newOperator);
    }

    /**
     * @notice Changes the fee recipient for new clones.
     * @param newFeeRecipient New recipient.
     * @custom:access onlyOwner
     */
    function setFeeRecipient(address newFeeRecipient) external onlyOwner {
        if (newFeeRecipient == address(0)) revert InvalidAddress();
        feeRecipient = newFeeRecipient;
        emit FeeRecipientUpdated(newFeeRecipient);
    }

    /**
     * @notice Changes the whitelisted token for new clones.
     * @param newToken New token.
     * @custom:access onlyOwner
     */
    function setToken(address newToken) external onlyOwner {
        if (newToken == address(0)) revert InvalidAddress();
        token = newToken;
        emit TokenUpdated(newToken);
    }
}

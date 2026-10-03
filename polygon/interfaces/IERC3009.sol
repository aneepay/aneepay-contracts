// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/**
 * @title IERC3009
 * @notice Minimal EIP-3009 interface (transferWithAuthorization).
 * @dev Used by the x402-gateway for settlement based on the payer's EIP-712 signature.
 *      Implemented by FiatToken-like tokens (USDC).
 */
interface IERC3009 {
    /**
     * @notice Transfers `value` tokens from `from` to `to` using an EIP-712 signature.
     * @param from Payer and authorization signer.
     * @param to Recipient of the funds.
     * @param value Transfer amount (atomic units).
     * @param validAfter Lower bound of the validity window (unix time, inclusive).
     * @param validBefore Upper bound of the validity window (unix time, exclusive).
     * @param nonce Unique one-time authorization nonce.
     * @param v Signature component (27/28).
     * @param r Signature component.
     * @param s Signature component.
     */
    function transferWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;

    /**
     * @notice Returns `true` if the authorization nonce has already been used.
     * @param authorizer Payer.
     * @param nonce Authorization nonce.
     * @return Whether the nonce has been used.
     */
    function authorizationState(address authorizer, bytes32 nonce) external view returns (bool);
}

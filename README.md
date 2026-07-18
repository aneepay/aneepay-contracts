# aneepay-contracts

Smart contracts for the **Aneepay Non-custodial Payment Gateway**.

**PolygonStandardPayment.sol** — accept payments in any ERC20 token on Polygon with automatic 0.5% fee deduction.

## Contract

- **PolygonStandardPayment.sol** — universal ERC20 payment processor.

## Features

- Accept payments in **any ERC20 token** without a whitelist
- Automatic 0.5% fee (50 bps) calculation and distribution
- Reentrancy protection (`ReentrancyGuard`)
- Emergency pausable (`Pausable`) — freeze payments if needed
- Recovery of accidentally sent ERC20 tokens and native POL
- Full event logging for all operations

## Usage

### processPayment

```solidity
function processPayment(
    uint128 operationId,
    address token,
    uint256 amount,
    address recipient
) external returns (bool);
```

The payer must `approve` the contract to spend tokens before calling.

### Admin functions (owner only)

| Function | Description |
|---|---|
| `setFeeRecipient` | Change the fee recipient address |
| `pause` / `unpause` | Emergency pause / resume payments |
| `recoverTokens` | Withdraw accidentally sent ERC20 tokens |
| `recoverPOL` | Withdraw accidentally sent native POL |

### View functions

| Function | Description |
|---|---|
| `calculateAmounts` | Preview fee and net amount for a given total |

## Security

- `ReentrancyGuard` — protection against reentrancy attacks
- `Pausable` — emergency circuit breaker
- `SafeERC20` — safe ERC20 transfers
- `Ownable` — access control
- `receive()` reverts incoming native POL transactions

## Development

Requirements: [Foundry](https://book.getfoundry.sh/)

```bash
forge build
forge test
```

## License

MIT

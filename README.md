# aneepay-contracts

Smart contracts for the **Aneepay Non-custodial Payment Gateway** on Polygon.

Two settlement models share the same 0.5% (50 bps) protocol fee and the same
`PaymentProcessed` event signature, so off-chain listeners and webhooks can be reused across both:

| Contract                                                   | Model                                | Token scope                       | Initiator              |
| ---------------------------------------------------------- | ------------------------------------ | --------------------------------- | ---------------------- |
| `PolygonStandardPayment.sol`                               | Standard — universal ERC20 processor | **Any** ERC20, no whitelist       | Payer                  |
| `PolygonX402GatewayFactory.sol` + `PolygonX402Gateway.sol` | x402 — per-merchant clones           | One token whitelisted per factory | Operator (facilitator) |

## Contracts

| File                                    | Description                                                                    |
| --------------------------------------- | ------------------------------------------------------------------------------ |
| `polygon/PolygonStandardPayment.sol`    | Universal ERC20 payment processor with fee deduction                           |
| `polygon/PolygonX402GatewayFactory.sol` | Deploys and configures per-merchant gateway clones (EIP-1167, CREATE2)         |
| `polygon/PolygonX402Gateway.sol`        | Per-merchant clone: settles x402 payments in one whitelisted token             |
| `polygon/interfaces/IERC3009.sol`       | Minimal EIP-3009 interface (`transferWithAuthorization`, `authorizationState`) |

Solidity `^0.8.28`, OpenZeppelin Contracts v5.

---

## PolygonStandardPayment

Accepts payments in **any ERC20 token** without a whitelist. The payer `approve`s the
contract, then calls `processPayment`; the contract pulls the full amount, forwards the
0.5% fee to `feeRecipient`, and sends the net amount to `recipient`.

```solidity
function processPayment(
    uint128 operationId,
    address token,
    uint256 amount,
    address recipient
) external returns (bool);
```

### Features

- Any ERC20 token, no whitelist
- Automatic 0.5% fee (50 bps) calculation and distribution
- Reentrancy protection (`ReentrancyGuard`)
- Full event logging for all operations

---

## PolygonX402GatewayFactory

Holds the `PolygonX402Gateway` implementation and the whitelisted settlement token, and
deploys one clone per merchant account. Clones are created with
`Clones.cloneDeterministic(implementation, bytes32(accountId))` — the **`accountId` is the
CREATE2 salt**, so a given account can only be deployed once and its address is predictable.

```solidity
function createCloneFor(uint256 accountId, address merchant) external returns (address clone);
function predictClone(uint256 accountId) external view returns (address);
```

Only the **operator** may create clones, and the factory initializes each clone immediately
after deployment. This prevents a third party from front-running the initialization and
taking ownership of a clone.

---

## PolygonX402Gateway

A per-merchant clone (`Initializable`, constructor calls `_disableInitializers()`, so only
factory-created clones can be initialized). Merchant, operator, fee recipient, token and
factory are fixed at initialization time. Two settlement paths are available, both
`onlyOperator`, `whenNotPaused` and `nonReentrant`.

### processPaymentWithAuthorization — EIP-3009

```solidity
function processPaymentWithAuthorization(
    uint128 operationId,
    address from,
    uint256 value,
    uint256 validAfter,
    uint256 validBefore,
    bytes32 nonce,
    bytes calldata signature
) external returns (bool);
```

Calls `transferWithAuthorization` on the token, moving funds from `from` (the payer and
EIP-712 signer) into the clone. `signature` must be exactly 65 bytes (`r || s || v`, v = 27/28).

### settleWithPermit — EIP-2612 / DAI permit

```solidity
function settleWithPermit(
    uint128 operationId,
    address from,
    uint256 value,
    bytes calldata permitData
) external returns (bool);
```

`permitData` is the encoded permit call for the token (EIP-2612 USDC or DAI permit). The
clone executes it with a low-level call — reverting with `PermitFailed()` on failure — and
then pulls `value` with `safeTransferFrom`.

### View functions

Both payment contracts expose the same preview helper:

| Function                           | Description                                  |
| ---------------------------------- | -------------------------------------------- |
| `calculateAmounts(uint256 amount)` | Preview fee and net amount for a given total |

---

## Fees

Identical across both models, hardcoded as constants:

```solidity
FEE_BASIS_POINTS = 50;          // 0.5%
BASIS_POINTS_DIVISOR = 10000;
```

`fee = amount * 50 / 10000`, `net = amount - fee`. When the fee rounds down to zero (dust
amounts), the full `amount` goes to the merchant.

---

## Security

- `ReentrancyGuard` — protection against reentrancy attacks on all payment paths
- `Pausable` — emergency circuit breaker
- `SafeERC20` — safe ERC20 transfers (no-return tokens supported)
- `Ownable` / `onlyOperator` — access control; zero-address arguments are rejected
- EIP-1167 clones + `Initializable` with `_disableInitializers()` — the implementation
  cannot be initialized directly, and only the operator can create and configure clones
- Deterministic addresses (`predictClone`) — settlement targets are known before deployment
- `receive()` reverts incoming native POL on both payment contracts

## Deployment order

1. Deploy `PolygonX402Gateway` (implementation) — `_disableInitializers()` runs here.
2. Deploy `PolygonX402GatewayFactory` with the implementation, operator, fee recipient and token.
3. `createCloneFor(accountId, merchant)` per merchant; use `predictClone` beforehand.

`PolygonStandardPayment` is standalone and can be deployed at any time.

## Development

Requirements: [Foundry](https://book.getfoundry.sh/)

## License

MIT

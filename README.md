# VoxelEstate

A Clarity smart contract on the Stacks blockchain implementing a synthetic asset protocol for virtual real-estate index tracking. Users lock STX as collateral to mint vxRE — a synthetic token pegged to the VoxelEstate Virtual Real-Estate Index — and redeem it back for collateral at any time.

---

## Features

- **Synthetic minting** — Deposit STX collateral and mint vxRE tokens against a live oracle price.
- **Collateralized positions** — Each user holds an independent position tracking locked collateral and minted debt.
- **Over-collateralization enforcement** — Positions must maintain a minimum 150% collateral ratio at all times.
- **Redemption** — Burn vxRE tokens to proportionally release locked STX collateral.
- **Collateral management** — Top up or withdraw excess collateral without touching the synthetic balance.
- **Liquidation** — Third parties can liquidate under-collateralized positions (below 120%) and earn a 10% bonus.
- **Protocol fees** — Configurable mint and redeem fees (default 0.3%, max 5%) accumulate in an STX treasury.
- **Oracle system** — Owner-controlled whitelist of principals authorized to push price updates; updates expire after ~144 blocks (~1 day).
- **Action cooldown** — A 10-block cooldown between mint/redeem actions per user prevents same-block manipulation.
- **ERC-20-style transfers** — Transfer vxRE balances directly or via an approve/allowance delegation model.
- **Emergency pause** — Owner can halt all state-changing operations instantly.

---

## Contract Functions

### Read-Only

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-name` | — | `string-ascii` | Returns the index name. |
| `get-symbol` | — | `string-ascii` | Returns the token symbol (`vxRE`). |
| `get-total-supply` | — | `uint` | Total vxRE tokens currently in circulation. |
| `get-total-collateral` | — | `uint` | Total STX locked across all positions (micro-STX). |
| `get-index-price` | — | `{ price, last-updated, current-block }` | Current oracle price, the block it was last updated, and the current block height. |
| `get-synthetic-balance` | `who: principal` | `(ok uint)` | vxRE balance of the given principal. |
| `get-position-info` | `who: principal` | `(ok { collateral-stx, synthetic-minted, last-action-block, collateral-ratio-bps, is-liquidatable })` | Full position details including current health ratio and liquidation status. |
| `get-allowance` | `owner: principal`, `spender: principal` | `(ok uint)` | Approved transfer allowance from owner to spender. |
| `get-protocol-fees` | — | `(ok { mint-fee-bps, redeem-fee-bps, fee-treasury })` | Current fee configuration and accumulated treasury balance. |
| `is-paused` | — | `bool` | Whether the contract is currently paused. |
| `get-min-collateral-ratio` | — | `uint` | Minimum collateral ratio constant in basis points (15000). |
| `get-liquidation-ratio` | — | `uint` | Liquidation threshold in basis points (12000). |
| `quote-mint` | `synthetic-amount: uint` | `(ok { synthetic-out, synthetic-fee, min-collateral-stx, price-used })` | Preview the output and required collateral for a given mint amount before executing. |
| `quote-redeem` | `synthetic-amount: uint` | `(ok { stx-out, synthetic-fee, price-used })` | Preview the STX returned for burning a given synthetic amount before executing. |

---

### Public

#### Core Protocol

**`mint`**
```
(mint (synthetic-amount uint))
```
Locks the required STX collateral and mints `synthetic-amount` of vxRE. A mint fee is deducted from the output. The caller must not be within the 10-block cooldown window and the oracle price must be fresh. Requires at least 150% collateral ratio. Returns `{ synthetic-minted, collateral-locked }`.

---

**`redeem`**
```
(redeem (synthetic-amount uint))
```
Burns `synthetic-amount` of vxRE from the caller's balance and releases a proportional share of their locked STX collateral. A redeem fee is deducted. The remaining position (if any) must still satisfy the 150% collateral ratio after redemption. Returns `{ synthetic-burned, collateral-released }`.

---

**`add-collateral`**
```
(add-collateral (stx-amount uint))
```
Transfers `stx-amount` of STX from the caller to the contract and adds it to their position's collateral, improving the health ratio. No cooldown or fee applies. Returns the added amount.

---

**`withdraw-collateral`**
```
(withdraw-collateral (stx-amount uint))
```
Withdraws `stx-amount` of excess STX from the caller's position back to their wallet. The position must remain at or above 150% collateral ratio after withdrawal. Requires a valid, fresh oracle price. Returns the withdrawn amount.

---

#### Transfers and Allowances

**`transfer`**
```
(transfer (amount uint) (sender principal) (recipient principal))
```
Transfers `amount` of vxRE from `sender` to `recipient`. The caller must be either the sender or a principal with sufficient allowance. Deducts the allowance when called by a delegated spender.

---

**`approve`**
```
(approve (spender principal) (amount uint))
```
Grants `spender` the right to transfer up to `amount` of the caller's vxRE balance. The spender cannot be the caller.

---

#### Liquidation

**`liquidate`**
```
(liquidate (borrower principal) (synthetic-to-repay uint))
```
Liquidates an under-collateralized position. The caller burns `synthetic-to-repay` vxRE from their own balance, which cancels that portion of the borrower's debt. In return, the caller receives the equivalent STX value plus a 10% liquidation bonus, capped at the borrower's available collateral. The borrower's position must be below the 120% liquidation threshold. Self-liquidation is prohibited. Returns `{ synthetic-repaid, collateral-seized }`.

---

#### Oracle

**`update-price`**
```
(update-price (new-price uint))
```
Sets the index price in micro-USD (PRECISION = 1,000,000 = $1.00). Only callable by the contract owner or a whitelisted oracle principal. Price must be greater than zero. Records the current block height as the update timestamp.

---

#### Admin

**`set-paused`**
```
(set-paused (paused bool))
```
Pauses or unpauses the contract. When paused, all public state-changing functions revert. Owner only.

---

**`set-oracle`**
```
(set-oracle (oracle principal))
```
Adds a principal to the oracle whitelist, authorizing it to call `update-price`. Owner only.

---

**`remove-oracle`**
```
(remove-oracle (oracle principal))
```
Removes a principal from the oracle whitelist. Owner only.

---

**`set-mint-fee`**
```
(set-mint-fee (fee-bps uint))
```
Sets the mint fee in basis points (e.g., `30` = 0.3%). Cannot exceed `500` (5%). Owner only.

---

**`set-redeem-fee`**
```
(set-redeem-fee (fee-bps uint))
```
Sets the redeem fee in basis points. Cannot exceed `500` (5%). Owner only.

---

**`withdraw-fees`**
```
(withdraw-fees (amount uint))
```
Transfers `amount` of STX from the protocol fee treasury to the contract owner. Owner only.

---

**`set-index-name`**
```
(set-index-name (name (string-ascii 64)))
```
Updates the human-readable index name. Owner only.

---

**`set-index-symbol`**
```
(set-index-symbol (symbol (string-ascii 12)))
```
Updates the token symbol. Owner only.

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| u100 | `ERR-NOT-OWNER` | Caller is not the contract owner. |
| u101 | `ERR-NOT-AUTHORIZED` | Caller lacks permission for this action. |
| u102 | `ERR-PAUSED` | Contract is currently paused. |
| u103 | `ERR-INVALID-AMOUNT` | Amount is zero or otherwise invalid. |
| u104 | `ERR-INSUFFICIENT-BALANCE` | Caller does not have enough tokens. |
| u105 | `ERR-INSUFFICIENT-COLLATERAL` | Withdrawal exceeds available collateral. |
| u106 | `ERR-POSITION-NOT-FOUND` | No position exists for the given principal. |
| u107 | `ERR-ORACLE-STALE` | Oracle price has not been updated within the staleness window. |
| u108 | `ERR-BELOW-MIN-COLLATERAL` | Operation would push the position below 150% collateral ratio. |
| u109 | `ERR-ABOVE-MAX-SUPPLY` | Mint would exceed the 1 billion vxRE supply cap. |
| u110 | `ERR-ZERO-PRICE` | Oracle price is zero. |
| u111 | `ERR-LIQUIDATION-THRESHOLD` | Position does not meet liquidation conditions. |
| u112 | `ERR-SELF-LIQUIDATION` | A borrower cannot liquidate their own position. |
| u113 | `ERR-POSITION-HEALTHY` | Liquidation attempted on a position above the liquidation threshold. |
| u114 | `ERR-INVALID-FEE` | Fee exceeds the 5% maximum. |
| u115 | `ERR-COOLDOWN-ACTIVE` | Action attempted before the 10-block cooldown has elapsed. |

---

## Key Parameters

| Parameter | Value | Description |
|---|---|---|
| `PRECISION` | 1,000,000 | Fixed-point precision (6 decimal places). |
| `MIN-COLLATERAL-RATIO` | 15000 bps (150%) | Minimum collateral ratio to open or maintain a position. |
| `LIQUIDATION-RATIO` | 12000 bps (120%) | Collateral ratio below which a position can be liquidated. |
| `LIQUIDATION-BONUS` | 1000 bps (10%) | Bonus collateral awarded to the liquidator. |
| `MAX-SUPPLY` | 1,000,000,000,000,000 | Maximum total vxRE in circulation (1 billion with precision). |
| `ORACLE-STALENESS-BLOCKS` | 144 (~1 day) | Maximum age of an oracle price before it is considered stale. |
| `ACTION-COOLDOWN` | 10 blocks (~10 min) | Per-user cooldown between mint and redeem actions. |
| `DEFAULT-MINT-FEE` | 30 bps (0.3%) | Default fee charged on minting. |
| `DEFAULT-REDEEM-FEE` | 30 bps (0.3%) | Default fee charged on redemption. |
| `MAX-FEE` | 500 bps (5%) | Maximum configurable fee for mint or redeem. |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (optional, for integration tests)

### Setup

1. Install Clarinet by following the [official installation guide](https://docs.hiro.so/clarinet/getting-started).

2. Clone the repository:

```bash
git clone https://github.com/your-org/voxel-estate
cd voxel-estate
```

3. Verify the Clarinet project structure is in place:

```bash
clarinet check
```

This runs the Clarity type checker against all contracts in the project. A clean output confirms the contract has no syntax or type errors.

4. Run the test suite:

```bash
clarinet test
```

---

## Deployment

### Local Devnet

Start a local Stacks devnet to develop and test against:

```bash
clarinet devnet start
```

The contract is automatically deployed to the devnet. Use the Clarinet console to interact with it:

```bash
clarinet console
```

Example: push an initial price update as the contract owner:

```clarity
(contract-call? .voxel-estate update-price u2500000)
```

Example: mint 100 vxRE tokens:

```clarity
(contract-call? .voxel-estate mint u100000000)
```

### Testnet Deployment

1. Configure your deployer account in `settings/Testnet.toml` with a funded Stacks testnet address. Testnet STX is available from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Deploy using the Clarinet CLI:

```bash
clarinet deployments apply --testnet
```

3. Verify the deployment by looking up your contract address on the [Stacks Explorer](https://explorer.hiro.so/?chain=testnet).

4. After deployment, push an initial oracle price before any minting is possible:

```bash
stx call update-price u<price-in-micro-usd> \
  --contract <deployer-address>.voxel-estate \
  --testnet
```

### Mainnet Deployment

1. Configure `settings/Mainnet.toml` with your mainnet deployer address and ensure sufficient STX for transaction fees.

2. Review all admin parameters — especially fee rates, oracle whitelist, and the initial price feed — before deploying.

3. Deploy:

```bash
clarinet deployments apply --mainnet
```

4. After deployment, immediately push a valid oracle price and verify the contract is not paused before announcing availability to users.

---

## Security Considerations

- The contract owner has significant privileges: pausing, fee changes, oracle management, and fee withdrawal. Use a multisig principal for the owner in production.
- Oracle price freshness is enforced on-chain (144-block window), but the accuracy of the price itself depends entirely on the trustworthiness of the oracle principal(s).
- The 10-block cooldown mitigates same-transaction or flash-loan style mint/redeem cycles but does not eliminate all MEV vectors on Stacks.
- Liquidations rely on the oracle price being up to date. A stale or manipulated price can allow unhealthy positions to persist or trigger premature liquidations.

---

## License

MIT
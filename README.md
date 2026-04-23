# ⚡ Uniswap V2 Cross-Pair Flash Arbitrage

<div align="center">

![Solidity](https://img.shields.io/badge/Solidity-0.8.24-363636?logo=solidity&logoColor=white)
![Foundry](https://img.shields.io/badge/Foundry-Framework-FFB000)
![DEX](https://img.shields.io/badge/DEX-UniswapV2%20Style-1f6feb)
![Network](https://img.shields.io/badge/Network-Ethereum%20Mainnet-3c3c3d?logo=ethereum&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-0b5fff)

</div>

A Foundry project implementing a guarded cross-pair flash arbitrage strategy for UniswapV2-style AMMs.

The main contract, `UniswapV2CrossPairFlashArb`, borrows from one pair (`pair0`) via flash swap, sells into another pair (`pair1`), repays `pair0`, and sends profit to a beneficiary if profitability constraints are met.

## ✨ Highlights

- Role-gated execution using `AccessControl`
- Emergency pause/sweep controls
- Pair/token allowlists
- Per-pair fee configuration
- Strict callback validation to prevent spoofed calls
- Profit floor enforcement (`minProfit`)
- Unit tests + fork tests + deployment scripts

## 🧩 Architecture

```mermaid
flowchart LR
    OP[Operator] -->|executeFlashSwap| ARB[UniswapV2CrossPairFlashArb]
    ARB -->|flash borrow| P0[pair0]
    P0 -->|callback| ARB
    ARB -->|sell borrowed token| P1[pair1]
    P1 -->|receive repayment token| ARB
    ARB -->|repay| P0
    ARB -->|profit| BEN[Beneficiary]
```

## 🧠 Contract Overview

### `src/UniswapV2CrossPairFlashArb.sol`

Core contract.

Main controls:

- `DEFAULT_ADMIN_ROLE`
  - configure allowlists
  - configure fee params
  - pause/unpause
  - sweep tokens while paused
- `OPERATOR_ROLE`
  - execute flash arbitrage

Execution flow (`executeFlashSwap`):

1. Validate params (`pair0`, `pair1`, amount, deadline, allowlists).
2. Compute `borrowAmount` from `pair0` reserves and fee config.
3. Initiate flash swap on `pair0`.
4. In `uniswapV2Call`, validate caller/sender/data hash.
5. Sell borrowed asset into `pair1`.
6. Verify `amountReceivedFromPair1 >= amountIn + minProfit`.
7. Repay `pair0`, transfer profit to beneficiary.

### `src/constants/MainnetAddressBook.sol`

Contains Ethereum mainnet constants:

- `WETH`, `USDC`, `USDT`, `DAI`
- Uniswap V2 factory/router
- SushiSwap V2 factory/router
- standard V2 fee constants (`997/1000`)

### `src/interfaces/uniswap-v2/*.sol`

Minimal interfaces used by contract/tests:

- `IUniswapV2Pair`
- `IUniswapV2Factory`


## 📁 Project Structure

```text
Arb_2/
├── foundry.toml
├── README.md
├── script/
│   ├── DeployMainnetAddressBook.s.sol
│   └── DeployUniswapV2CrossPairFlashArb.s.sol
├── src/
│   ├── UniswapV2CrossPairFlashArb.sol
│   ├── constants/
│   │   └── MainnetAddressBook.sol
│   └── interfaces/
│       └── uniswap-v2/
│           ├── IUniswapV2Factory.sol
│           └── IUniswapV2Pair.sol
└── test/
    ├── MainnetAddressBook.t.sol
    ├── UniswapV2CrossPairFlashArb.fork.t.sol
    ├── UniswapV2CrossPairFlashArb.unit.t.sol
    └── mocks/
        ├── MockERC20.sol
        ├── MockIntruder.sol
        └── MockV2Pair.sol
```

## ⚙️ Setup

### Prerequisites

- Foundry installed: https://book.getfoundry.sh/getting-started/installation

### Install dependencies

```bash
forge install
```

### Build

```bash
forge build --offline
```

### Format

```bash
forge fmt
```

## 🧪 Testing

### Unit + all local tests

```bash
forge test --offline
```

### Fork tests (mainnet)

Set your RPC URL:

```bash
export MAINNET_RPC_URL=<YOUR_ETHEREUM_MAINNET_RPC>
```

Run fork suite:

```bash
forge test --match-path test/UniswapV2CrossPairFlashArb.fork.t.sol -vv
```

## 📊 Coverage

Source-only coverage (excluding tests and scripts):

```bash
forge coverage --offline --report summary --exclude-tests --no-match-coverage 'script/'
```

Current source metrics for `UniswapV2CrossPairFlashArb.sol` are above the 90% target for lines/statements.

## 🚀 Deployment

### Deploy constants contract

```bash
forge script script/DeployMainnetAddressBook.s.sol:DeployMainnetAddressBookScript \
  --rpc-url <RPC_URL> --private-key <PRIVATE_KEY> --broadcast
```

### Deploy flash arb contract

Required environment variables:

- `ARB_ADMIN` = admin address
- `ARB_OPERATOR` = operator address

Example:

```bash
ARB_ADMIN=<ADMIN_ADDRESS> \
ARB_OPERATOR=<OPERATOR_ADDRESS> \
forge script script/DeployUniswapV2CrossPairFlashArb.s.sol:DeployUniswapV2CrossPairFlashArbScript \
  --rpc-url <RPC_URL> --private-key <PRIVATE_KEY> --broadcast
```

## ⚠️ Important Notes

- This strategy is sensitive to slippage, MEV, and timing.
- Keep deadlines short.
- Carefully set `minProfit` and fee configs.
- Always run fork tests and dry-run scripts before broadcast.
- Start with small sizes in production.


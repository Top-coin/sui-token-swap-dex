# Token Swap DEX

A decentralized exchange (DEX) smart contract built on Sui Move implementing an Automated Market Maker (AMM) with constant product formula (x * y = k).

## Features

- **Liquidity Pools**: Create pools for any token pair
- **AMM Swaps**: Swap tokens using constant product formula
- **LP Tokens**: Receive LP tokens representing pool shares
- **Configurable Fees**: Admin can adjust swap fees (default 0.3%)
- **Slippage Protection**: Set minimum output amounts for swaps

## Architecture

```
┌─────────────────────────────────────────┐
│              Liquidity Pool             │
├─────────────────────────────────────────┤
│  Reserve X  │  Reserve Y  │  LP Supply  │
├─────────────────────────────────────────┤
│        x * y = k (Constant Product)     │
└─────────────────────────────────────────┘
```

## Usage

### Create a Pool
```move
let admin_cap = dex::create_pool<TokenA, TokenB>(ctx);
```

### Add Liquidity
```move
let lp_coin = dex::add_liquidity(pool, coin_x, coin_y, ctx);
```

### Swap Tokens
```move
let coin_out = dex::swap_x_to_y(pool, coin_in, min_amount_out, ctx);
```

### Remove Liquidity
```move
let (coin_x, coin_y) = dex::remove_liquidity(pool, lp_coin, ctx);
```

## Build & Test

```bash
sui move build
sui move test
```

## Deploy

```bash
sui client publish --gas-budget 100000000
```

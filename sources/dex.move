/// Token Swap DEX - Decentralized Exchange on Sui
/// Implements automated market maker (AMM) with constant product formula
module token_swap_dex::dex {
    use sui::object::{Self, UID, ID};
    use sui::coin::{Self, Coin};
    use sui::balance::{Self, Balance, Supply};
    use sui::tx_context::{Self, TxContext};
    use sui::transfer;
    use sui::event;
    use sui::math;

    // ======== Constants ========
    const FEE_SCALING: u64 = 10000;
    const FEE_PERCENT: u64 = 30; // 0.3% fee
    const MIN_LIQUIDITY: u64 = 1000;

    // ======== Errors ========
    const EZeroAmount: u64 = 0;
    const EReservesEmpty: u64 = 1;
    const EInsufficientLiquidity: u64 = 2;
    const ESlippageExceeded: u64 = 3;
    const EInvalidFeePercent: u64 = 4;

    // ======== Types ========

    /// LP Token representing liquidity provider shares
    public struct LP<phantom X, phantom Y> has drop {}

    /// Liquidity Pool holding two token reserves
    public struct Pool<phantom X, phantom Y> has key {
        id: UID,
        reserve_x: Balance<X>,
        reserve_y: Balance<Y>,
        lp_supply: Supply<LP<X, Y>>,
        fee_percent: u64,
    }

    /// Admin capability for pool management
    public struct PoolAdminCap has key, store {
        id: UID,
        pool_id: ID,
    }

    // ======== Events ========

    public struct PoolCreated has copy, drop {
        pool_id: ID,
        creator: address,
    }

    public struct LiquidityAdded has copy, drop {
        pool_id: ID,
        amount_x: u64,
        amount_y: u64,
        lp_minted: u64,
    }

    public struct LiquidityRemoved has copy, drop {
        pool_id: ID,
        amount_x: u64,
        amount_y: u64,
        lp_burned: u64,
    }

    public struct Swap has copy, drop {
        pool_id: ID,
        amount_in: u64,
        amount_out: u64,
        is_x_to_y: bool,
    }

    // ======== Public Functions ========

    /// Create a new liquidity pool
    public fun create_pool<X, Y>(ctx: &mut TxContext): PoolAdminCap {
        let pool = Pool<X, Y> {
            id: object::new(ctx),
            reserve_x: balance::zero(),
            reserve_y: balance::zero(),
            lp_supply: balance::create_supply(LP<X, Y> {}),
            fee_percent: FEE_PERCENT,
        };

        let pool_id = object::id(&pool);

        event::emit(PoolCreated {
            pool_id,
            creator: tx_context::sender(ctx),
        });

        transfer::share_object(pool);

        PoolAdminCap {
            id: object::new(ctx),
            pool_id,
        }
    }

    /// Add liquidity to the pool
    public fun add_liquidity<X, Y>(
        pool: &mut Pool<X, Y>,
        coin_x: Coin<X>,
        coin_y: Coin<Y>,
        ctx: &mut TxContext
    ): Coin<LP<X, Y>> {
        let amount_x = coin::value(&coin_x);
        let amount_y = coin::value(&coin_y);

        assert!(amount_x > 0 && amount_y > 0, EZeroAmount);

        let reserve_x = balance::value(&pool.reserve_x);
        let reserve_y = balance::value(&pool.reserve_y);
        let total_supply = balance::supply_value(&pool.lp_supply);

        let lp_amount = if (total_supply == 0) {
            // Initial liquidity
            let lp = math::sqrt(amount_x) * math::sqrt(amount_y);
            assert!(lp > MIN_LIQUIDITY, EInsufficientLiquidity);
            lp
        } else {
            // Proportional liquidity - guard against division by zero
            assert!(reserve_x > 0 && reserve_y > 0, EReservesEmpty);
            let lp_x = (amount_x * total_supply) / reserve_x;
            let lp_y = (amount_y * total_supply) / reserve_y;
            math::min(lp_x, lp_y)
        };

        balance::join(&mut pool.reserve_x, coin::into_balance(coin_x));
        balance::join(&mut pool.reserve_y, coin::into_balance(coin_y));

        let lp_balance = balance::increase_supply(&mut pool.lp_supply, lp_amount);

        event::emit(LiquidityAdded {
            pool_id: object::id(pool),
            amount_x,
            amount_y,
            lp_minted: lp_amount,
        });

        coin::from_balance(lp_balance, ctx)
    }

    /// Remove liquidity from the pool
    public fun remove_liquidity<X, Y>(
        pool: &mut Pool<X, Y>,
        lp_coin: Coin<LP<X, Y>>,
        ctx: &mut TxContext
    ): (Coin<X>, Coin<Y>) {
        let lp_amount = coin::value(&lp_coin);
        assert!(lp_amount > 0, EZeroAmount);

        let reserve_x = balance::value(&pool.reserve_x);
        let reserve_y = balance::value(&pool.reserve_y);
        let total_supply = balance::supply_value(&pool.lp_supply);

        // Guard against division by zero
        assert!(total_supply > 0, EInsufficientLiquidity);

        let amount_x = (lp_amount * reserve_x) / total_supply;
        let amount_y = (lp_amount * reserve_y) / total_supply;

        balance::decrease_supply(&mut pool.lp_supply, coin::into_balance(lp_coin));

        let coin_x = coin::from_balance(balance::split(&mut pool.reserve_x, amount_x), ctx);
        let coin_y = coin::from_balance(balance::split(&mut pool.reserve_y, amount_y), ctx);

        event::emit(LiquidityRemoved {
            pool_id: object::id(pool),
            amount_x,
            amount_y,
            lp_burned: lp_amount,
        });

        (coin_x, coin_y)
    }

    /// Swap token X for token Y
    public fun swap_x_to_y<X, Y>(
        pool: &mut Pool<X, Y>,
        coin_in: Coin<X>,
        min_out: u64,
        ctx: &mut TxContext
    ): Coin<Y> {
        let amount_in = coin::value(&coin_in);
        assert!(amount_in > 0, EZeroAmount);

        let reserve_x = balance::value(&pool.reserve_x);
        let reserve_y = balance::value(&pool.reserve_y);
        assert!(reserve_x > 0 && reserve_y > 0, EReservesEmpty);

        let amount_out = calculate_output(amount_in, reserve_x, reserve_y, pool.fee_percent);
        assert!(amount_out >= min_out, ESlippageExceeded);

        balance::join(&mut pool.reserve_x, coin::into_balance(coin_in));
        let out_balance = balance::split(&mut pool.reserve_y, amount_out);

        event::emit(Swap {
            pool_id: object::id(pool),
            amount_in,
            amount_out,
            is_x_to_y: true,
        });

        coin::from_balance(out_balance, ctx)
    }

    /// Swap token Y for token X
    public fun swap_y_to_x<X, Y>(
        pool: &mut Pool<X, Y>,
        coin_in: Coin<Y>,
        min_out: u64,
        ctx: &mut TxContext
    ): Coin<X> {
        let amount_in = coin::value(&coin_in);
        assert!(amount_in > 0, EZeroAmount);

        let reserve_x = balance::value(&pool.reserve_x);
        let reserve_y = balance::value(&pool.reserve_y);
        assert!(reserve_x > 0 && reserve_y > 0, EReservesEmpty);

        let amount_out = calculate_output(amount_in, reserve_y, reserve_x, pool.fee_percent);
        assert!(amount_out >= min_out, ESlippageExceeded);

        balance::join(&mut pool.reserve_y, coin::into_balance(coin_in));
        let out_balance = balance::split(&mut pool.reserve_x, amount_out);

        event::emit(Swap {
            pool_id: object::id(pool),
            amount_in,
            amount_out,
            is_x_to_y: false,
        });

        coin::from_balance(out_balance, ctx)
    }

    /// Update pool fee (admin only)
    public fun update_fee<X, Y>(
        _admin: &PoolAdminCap,
        pool: &mut Pool<X, Y>,
        new_fee: u64
    ) {
        assert!(new_fee <= 1000, EInvalidFeePercent); // Max 10%
        pool.fee_percent = new_fee;
    }

    // ======== View Functions ========

    /// Get pool reserves
    public fun get_reserves<X, Y>(pool: &Pool<X, Y>): (u64, u64) {
        (balance::value(&pool.reserve_x), balance::value(&pool.reserve_y))
    }

    /// Get LP token total supply
    public fun get_lp_supply<X, Y>(pool: &Pool<X, Y>): u64 {
        balance::supply_value(&pool.lp_supply)
    }

    /// Calculate expected output for a swap
    public fun get_amount_out<X, Y>(
        pool: &Pool<X, Y>,
        amount_in: u64,
        is_x_to_y: bool
    ): u64 {
        let (reserve_x, reserve_y) = get_reserves(pool);
        if (is_x_to_y) {
            calculate_output(amount_in, reserve_x, reserve_y, pool.fee_percent)
        } else {
            calculate_output(amount_in, reserve_y, reserve_x, pool.fee_percent)
        }
    }

    // ======== Internal Functions ========

    /// Calculate output amount using constant product formula with fee
    fun calculate_output(
        amount_in: u64,
        reserve_in: u64,
        reserve_out: u64,
        fee_percent: u64
    ): u64 {
        let amount_in_with_fee = amount_in * (FEE_SCALING - fee_percent);
        let numerator = amount_in_with_fee * reserve_out;
        let denominator = (reserve_in * FEE_SCALING) + amount_in_with_fee;
        numerator / denominator
    }
}

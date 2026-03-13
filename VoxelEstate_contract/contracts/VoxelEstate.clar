;; VoxelEstate - Synthetic Asset Contract for Virtual Real-Estate Index Tracking
;; Tracks a virtual real-estate index and allows minting/redeeming synthetic positions

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER               (err u100))
(define-constant ERR-NOT-AUTHORIZED          (err u101))
(define-constant ERR-PAUSED                  (err u102))
(define-constant ERR-INVALID-AMOUNT          (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE    (err u104))
(define-constant ERR-INSUFFICIENT-COLLATERAL (err u105))
(define-constant ERR-POSITION-NOT-FOUND      (err u106))
(define-constant ERR-ORACLE-STALE            (err u107))
(define-constant ERR-BELOW-MIN-COLLATERAL    (err u108))
(define-constant ERR-ABOVE-MAX-SUPPLY        (err u109))
(define-constant ERR-ZERO-PRICE              (err u110))
(define-constant ERR-LIQUIDATION-THRESHOLD   (err u111))
(define-constant ERR-SELF-LIQUIDATION        (err u112))
(define-constant ERR-POSITION-HEALTHY        (err u113))
(define-constant ERR-INVALID-FEE             (err u114))
(define-constant ERR-COOLDOWN-ACTIVE         (err u115))

;; Precision: 6 decimal places (1000000 = 1.0)
(define-constant PRECISION u1000000)

;; Collateral ratio thresholds (in basis points, 10000 = 100%)
;; Min collateral ratio: 150% = 15000 bps
(define-constant MIN-COLLATERAL-RATIO u15000)
;; Liquidation threshold: 120% = 12000 bps
(define-constant LIQUIDATION-RATIO u12000)
;; Liquidation bonus: 10% = 1000 bps
(define-constant LIQUIDATION-BONUS u1000)

;; Max total supply of synthetic tokens: 1 billion (with PRECISION)
(define-constant MAX-SUPPLY u1000000000000000)

;; Oracle staleness window: ~1 day in blocks (~144 blocks/day on Stacks)
(define-constant ORACLE-STALENESS-BLOCKS u144)

;; Mint/redeem cooldown in blocks (~10 minutes)
(define-constant ACTION-COOLDOWN u10)

;; Fee basis points (10000 = 100%)
;; Default mint fee: 0.3%
(define-constant DEFAULT-MINT-FEE u30)
;; Default redeem fee: 0.3%
(define-constant DEFAULT-REDEEM-FEE u30)
;; Max fee: 5%
(define-constant MAX-FEE u500)

;; ============================================================
;; Data Variables
;; ============================================================

(define-data-var contract-paused bool false)

;; Index metadata
(define-data-var index-name   (string-ascii 64) "VoxelEstate Virtual Real-Estate Index")
(define-data-var index-symbol (string-ascii 12) "vxRE")

;; Oracle price (in micro-USD per 1 index unit, i.e. PRECISION = $1.00)
(define-data-var index-price         uint u0)
(define-data-var price-last-updated  uint u0)
(define-data-var price-oracle        principal CONTRACT-OWNER)

;; Treasury / fee accumulator (in STX micro-units)
(define-data-var fee-treasury uint u0)

;; Protocol fees
(define-data-var mint-fee-bps   uint DEFAULT-MINT-FEE)
(define-data-var redeem-fee-bps uint DEFAULT-REDEEM-FEE)

;; Total synthetic tokens in circulation
(define-data-var total-supply uint u0)

;; Total STX locked as collateral
(define-data-var total-collateral uint u0)

;; ============================================================
;; Data Maps
;; ============================================================

;; Synthetic token balances
(define-map balances principal uint)

;; Collateralized positions per user
(define-map positions
  principal
  {
    collateral-stx:    uint,  ;; STX locked (in micro-STX)
    synthetic-minted:  uint,  ;; vxRE tokens minted against this collateral
    last-action-block: uint   ;; block of last mint/redeem for cooldown
  }
)

;; Approved operators (allowances for transferring on behalf)
(define-map allowances
  { owner: principal, spender: principal }
  uint
)

;; Admin whitelist for oracle updates
(define-map oracle-whitelist principal bool)

;; ============================================================
;; Private Helpers
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-oracle (caller principal))
  (or
    (is-eq caller CONTRACT-OWNER)
    (default-to false (map-get? oracle-whitelist caller))
  )
)

(define-private (check-not-paused)
  (if (var-get contract-paused)
    ERR-PAUSED
    (ok true)
  )
)

;; Returns current price, erroring if stale or zero
(define-private (get-valid-price)
  (let (
    (price      (var-get index-price))
    (last-block (var-get price-last-updated))
  )
    (asserts! (> price u0)
      ERR-ZERO-PRICE)
    (asserts! (<= (- stacks-block-height last-block) ORACLE-STALENESS-BLOCKS)
      ERR-ORACLE-STALE)
    (ok price)
  )
)

;; Converts STX (micro-STX) to synthetic token units given price
;; synthetic = (stx * PRECISION) / price
(define-private (stx-to-synthetic (stx-amount uint) (price uint))
  (/ (* stx-amount PRECISION) price)
)

;; Converts synthetic units to STX (micro-STX) given price
;; stx = (synthetic * price) / PRECISION
(define-private (synthetic-to-stx (synth-amount uint) (price uint))
  (/ (* synth-amount price) PRECISION)
)

;; Compute collateral ratio in basis points:
;;   ratio = (collateral_stx * 10000) / debt_stx_value
;; Returns large sentinel value if no debt
(define-private (collateral-ratio-bps
    (collateral-stx  uint)
    (synthetic-minted uint)
    (price           uint))
  (if (is-eq synthetic-minted u0)
    u999999
    (let ((debt-stx (synthetic-to-stx synthetic-minted price)))
      (if (is-eq debt-stx u0)
        u999999
        (/ (* collateral-stx u10000) debt-stx)
      )
    )
  )
)

;; Apply fee: returns tuple with net amount and fee amount
(define-private (apply-fee (amount uint) (fee-bps uint))
  (let ((fee (/ (* amount fee-bps) u10000)))
    { net: (- amount fee), fee: fee }
  )
)

(define-private (get-balance (who principal))
  (default-to u0 (map-get? balances who))
)

(define-private (get-position (who principal))
  (default-to
    { collateral-stx: u0, synthetic-minted: u0, last-action-block: u0 }
    (map-get? positions who)
  )
)

;; ============================================================
;; Read-Only Functions
;; ============================================================

(define-read-only (get-name)
  (var-get index-name)
)

(define-read-only (get-symbol)
  (var-get index-symbol)
)

(define-read-only (get-total-supply)
  (var-get total-supply)
)

(define-read-only (get-total-collateral)
  (var-get total-collateral)
)

(define-read-only (get-index-price)
  (ok {
    price:         (var-get index-price),
    last-updated:  (var-get price-last-updated),
    current-block: stacks-block-height
  })
)

(define-read-only (get-synthetic-balance (who principal))
  (ok (get-balance who))
)

(define-read-only (get-position-info (who principal))
  (let (
    (pos   (get-position who))
    (price (var-get index-price))
  )
    (ok {
      collateral-stx:       (get collateral-stx pos),
      synthetic-minted:     (get synthetic-minted pos),
      last-action-block:    (get last-action-block pos),
      collateral-ratio-bps:
        (if (> price u0)
          (collateral-ratio-bps
            (get collateral-stx pos)
            (get synthetic-minted pos)
            price)
          u0
        ),
      is-liquidatable:
        (if (> price u0)
          (< (collateral-ratio-bps
                (get collateral-stx pos)
                (get synthetic-minted pos)
                price)
             LIQUIDATION-RATIO)
          false
        )
    })
  )
)

(define-read-only (get-allowance (owner principal) (spender principal))
  (ok (default-to u0 (map-get? allowances { owner: owner, spender: spender })))
)

(define-read-only (get-protocol-fees)
  (ok {
    mint-fee-bps:   (var-get mint-fee-bps),
    redeem-fee-bps: (var-get redeem-fee-bps),
    fee-treasury:   (var-get fee-treasury)
  })
)

(define-read-only (is-paused)
  (var-get contract-paused)
)

(define-read-only (get-min-collateral-ratio)
  MIN-COLLATERAL-RATIO
)

(define-read-only (get-liquidation-ratio)
  LIQUIDATION-RATIO
)

;; How much STX is needed to mint a given amount of synthetic tokens at current price
(define-read-only (quote-mint (synthetic-amount uint))
  (let ((price (var-get index-price)))
    (if (is-eq price u0)
      (err ERR-ZERO-PRICE)
      (let (
        (debt-stx          (synthetic-to-stx synthetic-amount price))
        (collateral-needed (/ (* debt-stx MIN-COLLATERAL-RATIO) u10000))
        (fee-result        (apply-fee synthetic-amount (var-get mint-fee-bps)))
        (net-synth         (get net fee-result))
        (fee-synth         (get fee fee-result))
      )
        (ok {
          synthetic-out:      net-synth,
          synthetic-fee:      fee-synth,
          min-collateral-stx: collateral-needed,
          price-used:         price
        })
      )
    )
  )
)

;; How much STX is returned for redeeming a given amount of synthetic tokens
(define-read-only (quote-redeem (synthetic-amount uint))
  (let ((price (var-get index-price)))
    (if (is-eq price u0)
      (err ERR-ZERO-PRICE)
      (let (
        (fee-result (apply-fee synthetic-amount (var-get redeem-fee-bps)))
        (net-synth  (get net fee-result))
        (stx-out    (synthetic-to-stx net-synth price))
      )
        (ok {
          stx-out:       stx-out,
          synthetic-fee: (get fee fee-result),
          price-used:    price
        })
      )
    )
  )
)

;; ============================================================
;; Oracle Update
;; ============================================================

(define-public (update-price (new-price uint))
  (begin
    (asserts! (is-oracle tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> new-price u0)      ERR-ZERO-PRICE)
    (var-set index-price new-price)
    (var-set price-last-updated stacks-block-height)
    (print {
      event:   "price-updated",
      price:   new-price,
      updater: tx-sender,
      block:   stacks-block-height
    })
    (ok new-price)
  )
)

;; ============================================================
;; Mint Synthetic Tokens
;; ============================================================

;; Deposit STX collateral and mint vxRE synthetic tokens.
;; Caller must provide at least MIN-COLLATERAL-RATIO of collateral relative to minted value.
(define-public (mint (synthetic-amount uint))
  (let (
    (pos (get-position tx-sender))
  )
    (try! (check-not-paused))
    (asserts! (> synthetic-amount u0) ERR-INVALID-AMOUNT)

    ;; Cooldown check
    (asserts!
      (>= stacks-block-height
          (+ (get last-action-block pos) ACTION-COOLDOWN))
      ERR-COOLDOWN-ACTIVE)

    (let (
      (price      (try! (get-valid-price)))
      (fee-result (apply-fee synthetic-amount (var-get mint-fee-bps)))
      (net-synth  (get net fee-result))
      (fee-synth  (get fee fee-result))

      ;; Required collateral in micro-STX for requested synthetic at MIN-COLLATERAL-RATIO
      (debt-stx           (synthetic-to-stx synthetic-amount price))
      (required-collateral (/ (* debt-stx MIN-COLLATERAL-RATIO) u10000))

      ;; New position state
      (new-collateral   (+ (get collateral-stx pos) required-collateral))
      (new-minted       (+ (get synthetic-minted pos) synthetic-amount))
      (new-total-supply (+ (var-get total-supply) net-synth))
    )
      (asserts! (<= new-total-supply MAX-SUPPLY) ERR-ABOVE-MAX-SUPPLY)

      ;; Transfer STX collateral from user to contract
      (try! (stx-transfer? required-collateral tx-sender (as-contract tx-sender)))

      ;; Update position
      (map-set positions tx-sender {
        collateral-stx:    new-collateral,
        synthetic-minted:  new-minted,
        last-action-block: stacks-block-height
      })

      ;; Credit net synthetic to user balance
      (map-set balances tx-sender
        (+ (get-balance tx-sender) net-synth))

      ;; Fee retained as STX-equivalent in treasury (not issued as synthetic)
      (var-set fee-treasury
        (+ (var-get fee-treasury) (synthetic-to-stx fee-synth price)))

      ;; Update protocol totals
      (var-set total-supply     (+ (var-get total-supply) net-synth))
      (var-set total-collateral (+ (var-get total-collateral) required-collateral))

      (print {
        event:               "mint",
        user:                tx-sender,
        synthetic-requested: synthetic-amount,
        synthetic-minted:    net-synth,
        synthetic-fee:       fee-synth,
        collateral-locked:   required-collateral,
        price:               price,
        block:               stacks-block-height
      })
      (ok {
        synthetic-minted:  net-synth,
        collateral-locked: required-collateral
      })
    )
  )
)

;; ============================================================
;; Redeem Synthetic Tokens
;; ============================================================

;; Burn vxRE synthetic tokens and withdraw proportional STX collateral.
(define-public (redeem (synthetic-amount uint))
  (let (
    (pos (get-position tx-sender))
  )
    (try! (check-not-paused))
    (asserts! (> synthetic-amount u0)                               ERR-INVALID-AMOUNT)
    (asserts! (<= synthetic-amount (get synthetic-minted pos))      ERR-INSUFFICIENT-BALANCE)
    (asserts! (<= synthetic-amount (get-balance tx-sender))         ERR-INSUFFICIENT-BALANCE)

    ;; Cooldown check
    (asserts!
      (>= stacks-block-height
          (+ (get last-action-block pos) ACTION-COOLDOWN))
      ERR-COOLDOWN-ACTIVE)

    (let (
      (price        (try! (get-valid-price)))
      (fee-result   (apply-fee synthetic-amount (var-get redeem-fee-bps)))
      (net-synth    (get net fee-result))
      (fee-synth    (get fee fee-result))

      (total-minted       (get synthetic-minted pos))
      (total-coll         (get collateral-stx pos))

      ;; Release collateral proportional to the net synthetic being redeemed
      (collateral-release (/ (* total-coll net-synth) total-minted))

      (new-minted  (- total-minted synthetic-amount))
      (new-coll    (- total-coll collateral-release))

      ;; Check remaining ratio after partial redemption
      (new-ratio
        (if (> new-minted u0)
          (collateral-ratio-bps new-coll new-minted price)
          u999999))
    )
      (asserts!
        (or (is-eq new-minted u0)
            (>= new-ratio MIN-COLLATERAL-RATIO))
        ERR-BELOW-MIN-COLLATERAL)

      ;; Burn synthetic from user balance
      (map-set balances tx-sender
        (- (get-balance tx-sender) synthetic-amount))

      ;; Update position
      (map-set positions tx-sender {
        collateral-stx:    new-coll,
        synthetic-minted:  new-minted,
        last-action-block: stacks-block-height
      })

      ;; Release collateral STX to user
      (try! (as-contract (stx-transfer? collateral-release tx-sender tx-sender)))

      ;; Update protocol totals
      (var-set total-supply
        (- (var-get total-supply) net-synth))
      (var-set total-collateral
        (- (var-get total-collateral) collateral-release))

      ;; Fee stays in treasury
      (var-set fee-treasury
        (+ (var-get fee-treasury) (synthetic-to-stx fee-synth price)))

      (print {
        event:               "redeem",
        user:                tx-sender,
        synthetic-burned:    synthetic-amount,
        synthetic-net:       net-synth,
        synthetic-fee:       fee-synth,
        collateral-released: collateral-release,
        price:               price,
        block:               stacks-block-height
      })
      (ok {
        synthetic-burned:    synthetic-amount,
        collateral-released: collateral-release
      })
    )
  )
)

;; ============================================================
;; Add Collateral (Top-Up)
;; ============================================================

;; Add extra STX collateral to an existing position to improve health ratio.
(define-public (add-collateral (stx-amount uint))
  (let (
    (pos (get-position tx-sender))
  )
    (try! (check-not-paused))
    (asserts! (> stx-amount u0) ERR-INVALID-AMOUNT)

    (try! (stx-transfer? stx-amount tx-sender (as-contract tx-sender)))

    (map-set positions tx-sender
      (merge pos {
        collateral-stx: (+ (get collateral-stx pos) stx-amount)
      })
    )
    (var-set total-collateral (+ (var-get total-collateral) stx-amount))

    (print {
      event:          "add-collateral",
      user:           tx-sender,
      stx-added:      stx-amount,
      new-collateral: (+ (get collateral-stx pos) stx-amount),
      block:          stacks-block-height
    })
    (ok stx-amount)
  )
)

;; ============================================================
;; Withdraw Excess Collateral
;; ============================================================

;; Withdraw STX collateral as long as position remains above MIN-COLLATERAL-RATIO.
(define-public (withdraw-collateral (stx-amount uint))
  (let (
    (pos   (get-position tx-sender))
    (price (try! (get-valid-price)))
  )
    (try! (check-not-paused))
    (asserts! (> stx-amount u0)                             ERR-INVALID-AMOUNT)
    (asserts! (<= stx-amount (get collateral-stx pos))      ERR-INSUFFICIENT-COLLATERAL)

    (let (
      (new-coll  (- (get collateral-stx pos) stx-amount))
      (new-ratio
        (if (> (get synthetic-minted pos) u0)
          (collateral-ratio-bps new-coll (get synthetic-minted pos) price)
          u999999))
    )
      (asserts!
        (or (is-eq (get synthetic-minted pos) u0)
            (>= new-ratio MIN-COLLATERAL-RATIO))
        ERR-BELOW-MIN-COLLATERAL)

      (map-set positions tx-sender
        (merge pos { collateral-stx: new-coll }))
      (var-set total-collateral
        (- (var-get total-collateral) stx-amount))

      (try! (as-contract (stx-transfer? stx-amount tx-sender tx-sender)))

      (print {
        event:          "withdraw-collateral",
        user:           tx-sender,
        stx-withdrawn:  stx-amount,
        new-collateral: new-coll,
        block:          stacks-block-height
      })
      (ok stx-amount)
    )
  )
)

;; ============================================================
;; Transfer Synthetic Tokens
;; ============================================================

(define-public (transfer (amount uint) (sender principal) (recipient principal))
  (begin
    (try! (check-not-paused))
    (asserts! (> amount u0)                       ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq sender recipient))       ERR-INVALID-AMOUNT)

    ;; Only sender or an approved spender may call
    (asserts!
      (or
        (is-eq tx-sender sender)
        (>= (default-to u0
              (map-get? allowances { owner: sender, spender: tx-sender }))
            amount)
      )
      ERR-NOT-AUTHORIZED)

    (asserts! (<= amount (get-balance sender)) ERR-INSUFFICIENT-BALANCE)

    ;; Deduct allowance if transfer is delegated
    (if (not (is-eq tx-sender sender))
      (let ((current-allowance
              (default-to u0
                (map-get? allowances { owner: sender, spender: tx-sender }))))
        (map-set allowances
          { owner: sender, spender: tx-sender }
          (- current-allowance amount))
      )
      true
    )

    (map-set balances sender    (- (get-balance sender)    amount))
    (map-set balances recipient (+ (get-balance recipient) amount))

    (print {
      event:     "transfer",
      sender:    sender,
      recipient: recipient,
      amount:    amount,
      block:     stacks-block-height
    })
    (ok true)
  )
)

;; ============================================================
;; Approve / Allowance
;; ============================================================

(define-public (approve (spender principal) (amount uint))
  (begin
    (asserts! (not (is-eq tx-sender spender)) ERR-INVALID-AMOUNT)
    (map-set allowances { owner: tx-sender, spender: spender } amount)
    (print {
      event:   "approve",
      owner:   tx-sender,
      spender: spender,
      amount:  amount
    })
    (ok true)
  )
)

;; ============================================================
;; Liquidation
;; ============================================================

;; Liquidate an under-collateralized position.
;; The caller (liquidator) repays the debt by burning synthetic tokens
;; and receives the borrower's collateral plus a liquidation bonus.
(define-public (liquidate (borrower principal) (synthetic-to-repay uint))
  (let (
    (pos   (get-position borrower))
    (price (try! (get-valid-price)))
  )
    (try! (check-not-paused))
    (asserts! (not (is-eq tx-sender borrower))              ERR-SELF-LIQUIDATION)
    (asserts! (> synthetic-to-repay u0)                     ERR-INVALID-AMOUNT)
    (asserts! (<= synthetic-to-repay (get synthetic-minted pos)) ERR-INSUFFICIENT-BALANCE)

    ;; Ensure position is actually below the liquidation threshold
    (asserts!
      (< (collateral-ratio-bps
            (get collateral-stx pos)
            (get synthetic-minted pos)
            price)
         LIQUIDATION-RATIO)
      ERR-POSITION-HEALTHY)

    ;; Liquidator must hold enough synthetic tokens to cover the repayment
    (asserts! (<= synthetic-to-repay (get-balance tx-sender)) ERR-INSUFFICIENT-BALANCE)

    (let (
      ;; STX value of the repaid synthetic debt
      (debt-stx-value    (synthetic-to-stx synthetic-to-repay price))
      ;; Bonus paid to liquidator
      (bonus-stx         (/ (* debt-stx-value LIQUIDATION-BONUS) u10000))
      (collateral-seized (+ debt-stx-value bonus-stx))
      ;; Cap to actual collateral available
      (actual-seized
        (if (> collateral-seized (get collateral-stx pos))
          (get collateral-stx pos)
          collateral-seized))

      (new-minted (- (get synthetic-minted pos) synthetic-to-repay))
      (new-coll   (- (get collateral-stx pos)   actual-seized))
    )
      ;; Burn synthetic tokens from liquidator's balance
      (map-set balances tx-sender
        (- (get-balance tx-sender) synthetic-to-repay))

      ;; Update the borrower's position
      (map-set positions borrower {
        collateral-stx:    new-coll,
        synthetic-minted:  new-minted,
        last-action-block: (get last-action-block pos)
      })

      ;; Transfer seized collateral to liquidator
      (try! (as-contract (stx-transfer? actual-seized tx-sender tx-sender)))

      ;; Update protocol totals
      (var-set total-supply
        (- (var-get total-supply) synthetic-to-repay))
      (var-set total-collateral
        (- (var-get total-collateral) actual-seized))

      (print {
        event:             "liquidation",
        liquidator:        tx-sender,
        borrower:          borrower,
        synthetic-repaid:  synthetic-to-repay,
        collateral-seized: actual-seized,
        bonus-stx:         bonus-stx,
        price:             price,
        block:             stacks-block-height
      })
      (ok {
        synthetic-repaid:  synthetic-to-repay,
        collateral-seized: actual-seized
      })
    )
  )
)

;; ============================================================
;; Admin Functions
;; ============================================================

(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set contract-paused paused)
    (print { event: "pause-state-changed", paused: paused })
    (ok paused)
  )
)

(define-public (set-oracle (oracle principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set price-oracle oracle)
    (map-set oracle-whitelist oracle true)
    (print { event: "oracle-set", oracle: oracle })
    (ok oracle)
  )
)

(define-public (remove-oracle (oracle principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (map-delete oracle-whitelist oracle)
    (print { event: "oracle-removed", oracle: oracle })
    (ok oracle)
  )
)

(define-public (set-mint-fee (fee-bps uint))
  (begin
    (asserts! (is-owner)           ERR-NOT-OWNER)
    (asserts! (<= fee-bps MAX-FEE) ERR-INVALID-FEE)
    (var-set mint-fee-bps fee-bps)
    (print { event: "mint-fee-updated", fee-bps: fee-bps })
    (ok fee-bps)
  )
)

(define-public (set-redeem-fee (fee-bps uint))
  (begin
    (asserts! (is-owner)           ERR-NOT-OWNER)
    (asserts! (<= fee-bps MAX-FEE) ERR-INVALID-FEE)
    (var-set redeem-fee-bps fee-bps)
    (print { event: "redeem-fee-updated", fee-bps: fee-bps })
    (ok fee-bps)
  )
)

;; Withdraw accumulated protocol fees (STX) to the contract owner
(define-public (withdraw-fees (amount uint))
  (begin
    (asserts! (is-owner)                               ERR-NOT-OWNER)
    (asserts! (<= amount (var-get fee-treasury))        ERR-INSUFFICIENT-BALANCE)
    (var-set fee-treasury (- (var-get fee-treasury) amount))
    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER)))
    (print { event: "fees-withdrawn", amount: amount, recipient: CONTRACT-OWNER })
    (ok amount)
  )
)

(define-public (set-index-name (name (string-ascii 64)))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set index-name name)
    (ok name)
  )
)

(define-public (set-index-symbol (symbol (string-ascii 12)))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set index-symbol symbol)
    (ok symbol)
  )
)

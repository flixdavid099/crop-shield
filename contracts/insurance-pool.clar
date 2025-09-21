;; CropShield Insurance Pool Contract
;; Manages insurance pool creation, premium collection, and reserve management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-pool-not-active (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-policy-exists (err u106))
(define-constant err-invalid-coverage (err u107))
(define-constant err-pool-full (err u108))
(define-constant err-claim-exists (err u109))
(define-constant err-invalid-crop-type (err u110))

;; Pool management constants
(define-constant max-pool-participants u100)
(define-constant minimum-reserve-ratio u20) ;; 20% reserve requirement
(define-constant base-premium-rate u100) ;; Base premium: 1% of coverage
(define-constant drought-risk-multiplier u150) ;; 1.5x for drought-prone areas
(define-constant pest-risk-multiplier u120) ;; 1.2x for pest-prone areas

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var pool-id-nonce uint u0)
(define-data-var policy-id-nonce uint u0)
(define-data-var total-pools-created uint u0)
(define-data-var total-premiums-collected uint u0)

;; Data Maps
(define-map insurance-pools
  { pool-id: uint }
  {
    pool-manager: principal,
    crop-type: (string-ascii 50),
    region: (string-ascii 100),
    coverage-types: (list 10 (string-ascii 20)),
    total-capacity: uint,
    current-participants: uint,
    total-premiums: uint,
    reserve-balance: uint,
    risk-multiplier: uint,
    pool-status: (string-ascii 20),
    created-at: uint,
    season-start: uint,
    season-end: uint
  }
)

(define-map farmer-policies
  { farmer: principal, pool-id: uint }
  {
    policy-id: uint,
    coverage-amount: uint,
    premium-paid: uint,
    crop-acres: uint,
    farm-location: (string-ascii 100),
    policy-status: (string-ascii 20),
    joined-at: uint,
    last-premium-payment: uint
  }
)

(define-map pool-participants
  { pool-id: uint }
  { participants: (list 100 principal) }
)

(define-map premium-schedules
  { farmer: principal, pool-id: uint, period: uint }
  {
    amount-due: uint,
    due-date: uint,
    paid-date: (optional uint),
    payment-status: (string-ascii 15)
  }
)

(define-map pool-reserves
  { pool-id: uint }
  {
    total-reserves: uint,
    emergency-fund: uint,
    available-for-claims: uint,
    reserved-amount: uint
  }
)

(define-map crop-risk-factors
  { crop-type: (string-ascii 50), region: (string-ascii 100) }
  {
    drought-risk: uint,
    pest-risk: uint,
    disease-risk: uint,
    historical-loss-rate: uint,
    risk-score: uint
  }
)

;; Public Functions

;; Create a new insurance pool for specific crop type and region
(define-public (create-insurance-pool 
    (crop-type (string-ascii 50))
    (region (string-ascii 100))
    (coverage-types (list 10 (string-ascii 20)))
    (total-capacity uint)
    (season-start uint)
    (season-end uint)
  )
  (let (
    (pool-id (+ (var-get pool-id-nonce) u1))
    (risk-multiplier (calculate-risk-multiplier crop-type region))
  )
    (asserts! (not (var-get contract-paused)) err-pool-not-active)
    (asserts! (> total-capacity u0) err-invalid-amount)
    (asserts! (> season-end season-start) err-invalid-amount)
    (asserts! (is-valid-crop-type crop-type) err-invalid-crop-type)
    
    ;; Create pool record
    (map-set insurance-pools
      { pool-id: pool-id }
      {
        pool-manager: tx-sender,
        crop-type: crop-type,
        region: region,
        coverage-types: coverage-types,
        total-capacity: total-capacity,
        current-participants: u0,
        total-premiums: u0,
        reserve-balance: u0,
        risk-multiplier: risk-multiplier,
        pool-status: "active",
        created-at: stacks-block-height,
        season-start: season-start,
        season-end: season-end
      }
    )
    
    ;; Initialize pool reserves
    (map-set pool-reserves
      { pool-id: pool-id }
      {
        total-reserves: u0,
        emergency-fund: u0,
        available-for-claims: u0,
        reserved-amount: u0
      }
    )
    
    ;; Initialize participants list
    (map-set pool-participants
      { pool-id: pool-id }
      { participants: (list) }
    )
    
    (var-set pool-id-nonce pool-id)
    (var-set total-pools-created (+ (var-get total-pools-created) u1))
    (ok pool-id)
  )
)

;; Join an insurance pool by purchasing a policy
(define-public (join-insurance-pool 
    (pool-id uint)
    (coverage-amount uint)
    (crop-acres uint)
    (farm-location (string-ascii 100))
  )
  (let (
    (pool-info (unwrap! (map-get? insurance-pools { pool-id: pool-id }) err-not-found))
    (policy-id (+ (var-get policy-id-nonce) u1))
    (calculated-premium (calculate-premium pool-id coverage-amount crop-acres))
  )
    (asserts! (not (var-get contract-paused)) err-pool-not-active)
    (asserts! (is-eq (get pool-status pool-info) "active") err-pool-not-active)
    (asserts! (< (get current-participants pool-info) max-pool-participants) err-pool-full)
    (asserts! (> coverage-amount u0) err-invalid-coverage)
    (asserts! (> crop-acres u0) err-invalid-amount)
    (asserts! (is-none (map-get? farmer-policies { farmer: tx-sender, pool-id: pool-id })) err-policy-exists)
    
    ;; Transfer premium to contract
    (try! (stx-transfer? calculated-premium tx-sender (as-contract tx-sender)))
    
    ;; Create farmer policy
    (map-set farmer-policies
      { farmer: tx-sender, pool-id: pool-id }
      {
        policy-id: policy-id,
        coverage-amount: coverage-amount,
        premium-paid: calculated-premium,
        crop-acres: crop-acres,
        farm-location: farm-location,
        policy-status: "active",
        joined-at: stacks-block-height,
        last-premium-payment: stacks-block-height
      }
    )
    
    ;; Update pool statistics
    (map-set insurance-pools
      { pool-id: pool-id }
      (merge pool-info {
        current-participants: (+ (get current-participants pool-info) u1),
        total-premiums: (+ (get total-premiums pool-info) calculated-premium),
        reserve-balance: (+ (get reserve-balance pool-info) calculated-premium)
      })
    )
    
    ;; Update pool reserves
    (let ((current-reserves (default-to 
      { total-reserves: u0, emergency-fund: u0, available-for-claims: u0, reserved-amount: u0 }
      (map-get? pool-reserves { pool-id: pool-id }))))
      (map-set pool-reserves
        { pool-id: pool-id }
        (merge current-reserves {
          total-reserves: (+ (get total-reserves current-reserves) calculated-premium),
          available-for-claims: (+ (get available-for-claims current-reserves) 
                                 (/ (* calculated-premium u80) u100)), ;; 80% for claims
          emergency-fund: (+ (get emergency-fund current-reserves)
                           (/ (* calculated-premium u20) u100)) ;; 20% emergency fund
        })
      )
    )
    
    ;; Add farmer to participants list
    (let ((current-participants-list 
      (get participants (default-to { participants: (list) } 
                        (map-get? pool-participants { pool-id: pool-id })))))
      (map-set pool-participants
        { pool-id: pool-id }
        { participants: (unwrap! (as-max-len? (append current-participants-list tx-sender) u100) err-pool-full) }
      )
    )
    
    (var-set policy-id-nonce policy-id)
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) calculated-premium))
    (ok policy-id)
  )
)

;; Renew policy by paying additional premium
(define-public (renew-policy (pool-id uint) (additional-premium uint))
  (let (
    (policy-info (unwrap! (map-get? farmer-policies { farmer: tx-sender, pool-id: pool-id }) err-not-found))
    (pool-info (unwrap! (map-get? insurance-pools { pool-id: pool-id }) err-not-found))
  )
    (asserts! (not (var-get contract-paused)) err-pool-not-active)
    (asserts! (is-eq (get policy-status policy-info) "active") err-unauthorized)
    (asserts! (is-eq (get pool-status pool-info) "active") err-pool-not-active)
    (asserts! (> additional-premium u0) err-invalid-amount)
    
    ;; Transfer additional premium to contract
    (try! (stx-transfer? additional-premium tx-sender (as-contract tx-sender)))
    
    ;; Update policy with new premium payment
    (map-set farmer-policies
      { farmer: tx-sender, pool-id: pool-id }
      (merge policy-info {
        premium-paid: (+ (get premium-paid policy-info) additional-premium),
        last-premium-payment: stacks-block-height
      })
    )
    
    ;; Update pool reserves
    (let ((current-reserves (unwrap-panic (map-get? pool-reserves { pool-id: pool-id }))))
      (map-set pool-reserves
        { pool-id: pool-id }
        (merge current-reserves {
          total-reserves: (+ (get total-reserves current-reserves) additional-premium),
          available-for-claims: (+ (get available-for-claims current-reserves)
                               (/ (* additional-premium u80) u100)),
          emergency-fund: (+ (get emergency-fund current-reserves)
                           (/ (* additional-premium u20) u100))
        })
      )
    )
    
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) additional-premium))
    (ok true)
  )
)

;; Deactivate pool (pool manager only)
(define-public (deactivate-pool (pool-id uint))
  (let ((pool-info (unwrap! (map-get? insurance-pools { pool-id: pool-id }) err-not-found)))
    (asserts! (is-eq tx-sender (get pool-manager pool-info)) err-unauthorized)
    (asserts! (is-eq (get pool-status pool-info) "active") err-pool-not-active)
    
    (map-set insurance-pools
      { pool-id: pool-id }
      (merge pool-info { pool-status: "inactive" })
    )
    (ok true)
  )
)

;; Emergency pause contract (owner only)
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Resume contract operations (owner only)
(define-public (resume-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-pool-info (pool-id uint))
  (map-get? insurance-pools { pool-id: pool-id })
)

(define-read-only (get-farmer-policy (farmer principal) (pool-id uint))
  (map-get? farmer-policies { farmer: farmer, pool-id: pool-id })
)

(define-read-only (get-pool-reserves (pool-id uint))
  (map-get? pool-reserves { pool-id: pool-id })
)

(define-read-only (get-pool-participants (pool-id uint))
  (map-get? pool-participants { pool-id: pool-id })
)

(define-read-only (get-crop-risk-factors (crop-type (string-ascii 50)) (region (string-ascii 100)))
  (map-get? crop-risk-factors { crop-type: crop-type, region: region })
)

(define-read-only (calculate-premium (pool-id uint) (coverage-amount uint) (crop-acres uint))
  (let (
    (pool-info (unwrap-panic (map-get? insurance-pools { pool-id: pool-id })))
    (base-premium (/ (* coverage-amount base-premium-rate) u10000))
    (risk-adjusted-premium (/ (* base-premium (get risk-multiplier pool-info)) u100))
  )
    (+ risk-adjusted-premium (/ (* crop-acres u50) u1)) ;; Add per-acre fee
  )
)

(define-read-only (get-pool-statistics)
  {
    total-pools: (var-get total-pools-created),
    total-premiums: (var-get total-premiums-collected),
    contract-paused: (var-get contract-paused),
    current-pool-id: (var-get pool-id-nonce)
  }
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-contract-owner)
  contract-owner
)

;; Private helper functions

(define-private (calculate-risk-multiplier (crop-type (string-ascii 50)) (region (string-ascii 100)))
  (let (
    (risk-factors (map-get? crop-risk-factors { crop-type: crop-type, region: region }))
  )
    (match risk-factors
      factors (get risk-score factors)
      u100 ;; Default multiplier if no risk data available
    )
  )
)

(define-private (is-valid-crop-type (crop-type (string-ascii 50)))
  (or (is-eq crop-type "corn")
      (or (is-eq crop-type "wheat")
          (or (is-eq crop-type "soybeans")
              (or (is-eq crop-type "rice")
                  (or (is-eq crop-type "cotton")
                      (or (is-eq crop-type "barley")
                          (or (is-eq crop-type "oats")
                              (is-eq crop-type "sorghum"))))))))
)

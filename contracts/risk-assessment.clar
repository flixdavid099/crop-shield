;; CropShield Risk Assessment Contract
;; Handles claim processing, risk evaluation, and payout calculations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-claim-exists (err u204))
(define-constant err-invalid-claim-type (err u205))
(define-constant err-claim-not-pending (err u206))
(define-constant err-insufficient-reserves (err u207))
(define-constant err-invalid-evidence (err u208))
(define-constant err-validation-failed (err u209))
(define-constant err-claim-expired (err u210))

;; Claim processing constants
(define-constant claim-validation-period u1440) ;; 10 days in blocks
(define-constant minimum-validators u3) ;; Minimum validators required
(define-constant validation-threshold u66) ;; 66% approval threshold
(define-constant max-claim-amount-percentage u80) ;; Max 80% of coverage
(define-constant drought-severity-levels (list u25 u50 u75 u100)) ;; 25%, 50%, 75%, 100% loss
(define-constant pest-damage-levels (list u20 u40 u60 u80)) ;; 20%, 40%, 60%, 80% loss

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var claim-id-nonce uint u0)
(define-data-var total-claims-submitted uint u0)
(define-data-var total-claims-approved uint u0)
(define-data-var total-payouts-made uint u0)
(define-data-var total-payout-amount uint u0)

;; Data Maps
(define-map insurance-claims
  { claim-id: uint }
  {
    claimant: principal,
    pool-id: uint,
    claim-type: (string-ascii 20),
    loss-percentage: uint,
    claimed-amount: uint,
    evidence-hash: (buff 32),
    farm-coordinates: (string-ascii 50),
    incident-date: uint,
    claim-status: (string-ascii 20),
    submitted-at: uint,
    validation-deadline: uint,
    approved-amount: uint
  }
)

(define-map claim-validations
  { claim-id: uint, validator: principal }
  {
    validation-vote: bool,
    validation-comments: (string-ascii 200),
    validation-timestamp: uint,
    validator-stake: uint
  }
)

(define-map claim-validation-summary
  { claim-id: uint }
  {
    total-validators: uint,
    approval-votes: uint,
    rejection-votes: uint,
    validation-complete: bool,
    final-decision: (string-ascii 20)
  }
)

(define-map drought-assessments
  { region: (string-ascii 100), assessment-period: uint }
  {
    rainfall-level: uint,
    drought-severity: uint,
    affected-area-percentage: uint,
    crop-impact-factor: uint,
    assessment-date: uint,
    assessor: principal
  }
)

(define-map pest-infestation-reports
  { region: (string-ascii 100), report-period: uint }
  {
    pest-type: (string-ascii 50),
    infestation-level: uint,
    affected-crops: (list 10 (string-ascii 50)),
    damage-severity: uint,
    treatment-effectiveness: uint,
    report-date: uint,
    reporter: principal
  }
)

(define-map payout-records
  { claim-id: uint }
  {
    recipient: principal,
    payout-amount: uint,
    payout-date: uint,
    payout-status: (string-ascii 20),
    transaction-hash: (buff 32)
  }
)

(define-map validator-registry
  { validator: principal }
  {
    total-validations: uint,
    correct-validations: uint,
    accuracy-score: uint,
    stake-amount: uint,
    validator-status: (string-ascii 20),
    registered-at: uint
  }
)

;; Public Functions

;; Submit insurance claim for crop damage
(define-public (submit-claim 
    (pool-id uint)
    (claim-type (string-ascii 20))
    (loss-percentage uint)
    (evidence-hash (buff 32))
    (farm-coordinates (string-ascii 50))
    (incident-date uint)
  )
  (let (
    (claim-id (+ (var-get claim-id-nonce) u1))
    (calculated-claim-amount (calculate-claim-amount tx-sender pool-id loss-percentage))
  )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (is-valid-claim-type claim-type) err-invalid-claim-type)
    (asserts! (and (>= loss-percentage u1) (<= loss-percentage u100)) err-invalid-amount)
    (asserts! (> (len evidence-hash) u0) err-invalid-evidence)
    (asserts! (<= incident-date stacks-block-height) err-invalid-amount)
    
    ;; Create claim record
    (map-set insurance-claims
      { claim-id: claim-id }
      {
        claimant: tx-sender,
        pool-id: pool-id,
        claim-type: claim-type,
        loss-percentage: loss-percentage,
        claimed-amount: calculated-claim-amount,
        evidence-hash: evidence-hash,
        farm-coordinates: farm-coordinates,
        incident-date: incident-date,
        claim-status: "pending",
        submitted-at: stacks-block-height,
        validation-deadline: (+ stacks-block-height claim-validation-period),
        approved-amount: u0
      }
    )
    
    ;; Initialize validation summary
    (map-set claim-validation-summary
      { claim-id: claim-id }
      {
        total-validators: u0,
        approval-votes: u0,
        rejection-votes: u0,
        validation-complete: false,
        final-decision: "pending"
      }
    )
    
    (var-set claim-id-nonce claim-id)
    (var-set total-claims-submitted (+ (var-get total-claims-submitted) u1))
    (ok claim-id)
  )
)

;; Validate submitted claim (validator function)
(define-public (validate-claim 
    (claim-id uint)
    (validation-vote bool)
    (validation-comments (string-ascii 200))
    (validator-stake uint)
  )
  (let (
    (claim-info (unwrap! (map-get? insurance-claims { claim-id: claim-id }) err-not-found))
    (validation-summary (unwrap! (map-get? claim-validation-summary { claim-id: claim-id }) err-not-found))
  )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (is-eq (get claim-status claim-info) "pending") err-claim-not-pending)
    (asserts! (<= stacks-block-height (get validation-deadline claim-info)) err-claim-expired)
    (asserts! (> validator-stake u0) err-invalid-amount)
    (asserts! (is-none (map-get? claim-validations { claim-id: claim-id, validator: tx-sender })) err-claim-exists)
    
    ;; Transfer validator stake
    (try! (stx-transfer? validator-stake tx-sender (as-contract tx-sender)))
    
    ;; Record validation
    (map-set claim-validations
      { claim-id: claim-id, validator: tx-sender }
      {
        validation-vote: validation-vote,
        validation-comments: validation-comments,
        validation-timestamp: stacks-block-height,
        validator-stake: validator-stake
      }
    )
    
    ;; Update validation summary
    (map-set claim-validation-summary
      { claim-id: claim-id }
      {
        total-validators: (+ (get total-validators validation-summary) u1),
        approval-votes: (if validation-vote
                         (+ (get approval-votes validation-summary) u1)
                         (get approval-votes validation-summary)),
        rejection-votes: (if validation-vote
                          (get rejection-votes validation-summary)
                          (+ (get rejection-votes validation-summary) u1)),
        validation-complete: (>= (+ (get total-validators validation-summary) u1) minimum-validators),
        final-decision: "pending"
      }
    )
    
    ;; Update validator registry
    (let ((validator-info (default-to
      { total-validations: u0, correct-validations: u0, accuracy-score: u100,
        stake-amount: u0, validator-status: "active", registered-at: stacks-block-height }
      (map-get? validator-registry { validator: tx-sender }))))
      (map-set validator-registry
        { validator: tx-sender }
        (merge validator-info {
          total-validations: (+ (get total-validations validator-info) u1),
          stake-amount: (+ (get stake-amount validator-info) validator-stake)
        })
      )
    )
    
    (ok true)
  )
)

;; Process claim after validation period
(define-public (process-claim (claim-id uint))
  (let (
    (claim-info (unwrap! (map-get? insurance-claims { claim-id: claim-id }) err-not-found))
    (validation-summary (unwrap! (map-get? claim-validation-summary { claim-id: claim-id }) err-not-found))
  )
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (is-eq (get claim-status claim-info) "pending") err-claim-not-pending)
    (asserts! (or (> stacks-block-height (get validation-deadline claim-info))
              (get validation-complete validation-summary)) err-validation-failed)
    
    (let (
      (approval-rate (if (> (get total-validators validation-summary) u0)
                      (/ (* (get approval-votes validation-summary) u100)
                         (get total-validators validation-summary))
                      u0))
      (claim-approved (>= approval-rate validation-threshold))
      (final-payout-amount (if claim-approved
                            (calculate-final-payout claim-id)
                            u0))
    )
      ;; Update claim status
      (map-set insurance-claims
        { claim-id: claim-id }
        (merge claim-info {
          claim-status: (if claim-approved "approved" "rejected"),
          approved-amount: final-payout-amount
        })
      )
      
      ;; Update validation summary with final decision
      (map-set claim-validation-summary
        { claim-id: claim-id }
        (merge validation-summary {
          final-decision: (if claim-approved "approved" "rejected")
        })
      )
      
      ;; Process payout if approved
      (if claim-approved
        (begin
          (try! (process-payout claim-id final-payout-amount))
          (var-set total-claims-approved (+ (var-get total-claims-approved) u1))
          (var-set total-payout-amount (+ (var-get total-payout-amount) final-payout-amount))
        )
        true
      )
      
      (ok claim-approved)
    )
  )
)

;; Submit drought assessment report
(define-public (submit-drought-assessment 
    (region (string-ascii 100))
    (assessment-period uint)
    (rainfall-level uint)
    (drought-severity uint)
    (affected-area-percentage uint)
    (crop-impact-factor uint)
  )
  (begin
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (<= drought-severity u100) err-invalid-amount)
    (asserts! (<= affected-area-percentage u100) err-invalid-amount)
    (asserts! (<= crop-impact-factor u100) err-invalid-amount)
    
    (map-set drought-assessments
      { region: region, assessment-period: assessment-period }
      {
        rainfall-level: rainfall-level,
        drought-severity: drought-severity,
        affected-area-percentage: affected-area-percentage,
        crop-impact-factor: crop-impact-factor,
        assessment-date: stacks-block-height,
        assessor: tx-sender
      }
    )
    (ok true)
  )
)

;; Submit pest infestation report
(define-public (submit-pest-report 
    (region (string-ascii 100))
    (report-period uint)
    (pest-type (string-ascii 50))
    (infestation-level uint)
    (affected-crops (list 10 (string-ascii 50)))
    (damage-severity uint)
    (treatment-effectiveness uint)
  )
  (begin
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    (asserts! (<= infestation-level u100) err-invalid-amount)
    (asserts! (<= damage-severity u100) err-invalid-amount)
    (asserts! (<= treatment-effectiveness u100) err-invalid-amount)
    
    (map-set pest-infestation-reports
      { region: region, report-period: report-period }
      {
        pest-type: pest-type,
        infestation-level: infestation-level,
        affected-crops: affected-crops,
        damage-severity: damage-severity,
        treatment-effectiveness: treatment-effectiveness,
        report-date: stacks-block-height,
        reporter: tx-sender
      }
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

(define-read-only (get-claim-info (claim-id uint))
  (map-get? insurance-claims { claim-id: claim-id })
)

(define-read-only (get-claim-validation-summary (claim-id uint))
  (map-get? claim-validation-summary { claim-id: claim-id })
)

(define-read-only (get-claim-validation (claim-id uint) (validator principal))
  (map-get? claim-validations { claim-id: claim-id, validator: validator })
)

(define-read-only (get-drought-assessment (region (string-ascii 100)) (assessment-period uint))
  (map-get? drought-assessments { region: region, assessment-period: assessment-period })
)

(define-read-only (get-pest-report (region (string-ascii 100)) (report-period uint))
  (map-get? pest-infestation-reports { region: region, report-period: report-period })
)

(define-read-only (get-payout-record (claim-id uint))
  (map-get? payout-records { claim-id: claim-id })
)

(define-read-only (get-validator-info (validator principal))
  (map-get? validator-registry { validator: validator })
)

(define-read-only (get-contract-statistics)
  {
    total-claims: (var-get total-claims-submitted),
    approved-claims: (var-get total-claims-approved),
    total-payouts: (var-get total-payouts-made),
    total-payout-amount: (var-get total-payout-amount),
    current-claim-id: (var-get claim-id-nonce)
  }
)

(define-read-only (calculate-claim-amount (claimant principal) (pool-id uint) (loss-percentage uint))
  (let (
    (policy-info (contract-call? .insurance-pool get-farmer-policy claimant pool-id))
  )
    (match policy-info
      policy-data 
        (let ((coverage-amount (get coverage-amount policy-data)))
          (/ (* coverage-amount loss-percentage max-claim-amount-percentage) u10000))
      u0
    )
  )
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-contract-owner)
  contract-owner
)

;; Private helper functions

(define-private (is-valid-claim-type (claim-type (string-ascii 20)))
  (or (is-eq claim-type "drought")
      (or (is-eq claim-type "pest")
          (or (is-eq claim-type "disease")
              (or (is-eq claim-type "hail")
                  (or (is-eq claim-type "frost")
                      (is-eq claim-type "flood")))))))

(define-private (calculate-final-payout (claim-id uint))
  (let (
    (claim-info (unwrap-panic (map-get? insurance-claims { claim-id: claim-id })))
  )
    ;; Apply damage severity adjustments
    (/ (* (get claimed-amount claim-info) u90) u100) ;; 90% of claimed amount
  )
)

(define-private (process-payout (claim-id uint) (payout-amount uint))
  (let (
    (claim-info (unwrap-panic (map-get? insurance-claims { claim-id: claim-id })))
  )
    ;; Transfer payout to claimant
    (try! (as-contract (stx-transfer? payout-amount tx-sender (get claimant claim-info))))
    
    ;; Record payout transaction
    (map-set payout-records
      { claim-id: claim-id }
      {
        recipient: (get claimant claim-info),
        payout-amount: payout-amount,
        payout-date: stacks-block-height,
        payout-status: "completed",
        transaction-hash: (sha256 (unwrap-panic (to-consensus-buff? { claim-id: claim-id, amount: payout-amount })))
      }
    )
    
    (var-set total-payouts-made (+ (var-get total-payouts-made) u1))
    (ok true)
  )
)

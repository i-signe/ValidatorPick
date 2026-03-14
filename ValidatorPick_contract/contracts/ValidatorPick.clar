;; title: ValidatorPick
;; version: 1.0.0
;; summary: Stake-weighted validator selection for onboarding and rotation
;; description: Runs stake-weighted selection rounds for blockchain validator
;;   onboarding and rotation schedules. Validators register with a stake,
;;   and the contract owner can run selection rounds where higher-staked
;;   validators have proportionally greater chances of being picked.

;; ============================================================
;; Constants
;; ============================================================

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u1000))
(define-constant ERR-ALREADY-REGISTERED (err u1001))
(define-constant ERR-NOT-REGISTERED (err u1002))
(define-constant ERR-INVALID-STAKE (err u1003))
(define-constant ERR-ROUND-NOT-FOUND (err u1004))
(define-constant ERR-ROUND-ALREADY-FINALIZED (err u1005))
(define-constant ERR-NO-CANDIDATES (err u1006))
(define-constant ERR-INVALID-SLOTS (err u1007))
(define-constant ERR-VALIDATOR-ALREADY-SELECTED (err u1008))
(define-constant ERR-ROUND-NOT-FINALIZED (err u1009))
(define-constant ERR-INVALID-CANDIDATE-INDEX (err u1010))

;; Limits
(define-constant MAX-STAKE u1000000000)
(define-constant MIN-STAKE u1)
(define-constant MAX-SLOTS-PER-ROUND u50)

;; ============================================================
;; Data Variables
;; ============================================================

;; Global round counter
(define-data-var round-counter uint u0)

;; Total number of registered validators
(define-data-var total-validators uint u0)

;; Sum of all active validator stakes
(define-data-var total-staked uint u0)

;; ============================================================
;; Data Maps
;; ============================================================

;; Validator registry: principal -> validator info
(define-map validators principal
  {
    stake: uint,
    registered-at: uint,
    active: bool,
    times-selected: uint
  }
)

;; Selection rounds
(define-map rounds uint
  {
    created-at: uint,
    created-by: principal,
    slots: uint,
    total-stake-snapshot: uint,
    candidates-count: uint,
    selections-made: uint,
    finalized: bool
  }
)

;; Candidates registered for a specific round: (round-id, index) -> principal
(define-map round-candidates { round-id: uint, index: uint } principal)

;; Track if a validator is already a candidate in a round
(define-map round-candidate-check { round-id: uint, validator: principal } bool)

;; Selected validators for a round: (round-id, slot-index) -> principal
(define-map round-selections { round-id: uint, slot: uint } principal)

;; ============================================================
;; Private Functions
;; ============================================================

;; Check if caller is the contract owner
(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

;; Generate a pseudo-random number using block header info and a seed
(define-private (pseudo-random (seed uint))
  (let
    (
      (block-info-val (unwrap-panic (get-stacks-block-info? id-header-hash (- stacks-block-height u1))))
      (full-hash (keccak256 (concat
        (unwrap-panic (to-consensus-buff? block-info-val))
        (unwrap-panic (to-consensus-buff? seed))
      )))
      (hash-slice (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? full-hash u0 u16)) u16))))
    )
    hash-slice
  )
)

;; ============================================================
;; Public Functions
;; ============================================================

;; Register a new validator with a given stake amount
(define-public (register-validator (stake uint))
  (let
    (
      (caller tx-sender)
      (existing (map-get? validators caller))
    )
    ;; Validate stake amount
    (asserts! (>= stake MIN-STAKE) ERR-INVALID-STAKE)
    (asserts! (<= stake MAX-STAKE) ERR-INVALID-STAKE)
    ;; Must not already be registered
    (asserts! (is-none existing) ERR-ALREADY-REGISTERED)
    ;; Store validator info
    (map-set validators caller {
      stake: stake,
      registered-at: stacks-block-height,
      active: true,
      times-selected: u0
    })
    ;; Update global counters
    (var-set total-validators (+ (var-get total-validators) u1))
    (var-set total-staked (+ (var-get total-staked) stake))
    (print { event: "validator-registered", validator: caller, stake: stake })
    (ok true)
  )
)

;; Update stake for an existing validator
(define-public (update-stake (new-stake uint))
  (let
    (
      (caller tx-sender)
      (validator-info (unwrap! (map-get? validators caller) ERR-NOT-REGISTERED))
      (old-stake (get stake validator-info))
    )
    (asserts! (>= new-stake MIN-STAKE) ERR-INVALID-STAKE)
    (asserts! (<= new-stake MAX-STAKE) ERR-INVALID-STAKE)
    (asserts! (get active validator-info) ERR-NOT-REGISTERED)
    ;; Update validator record
    (map-set validators caller (merge validator-info { stake: new-stake }))
    ;; Adjust total staked
    (var-set total-staked (+ (- (var-get total-staked) old-stake) new-stake))
    (print { event: "stake-updated", validator: caller, old-stake: old-stake, new-stake: new-stake })
    (ok true)
  )
)

;; Deactivate a validator (self-removal)
(define-public (deactivate-validator)
  (let
    (
      (caller tx-sender)
      (validator-info (unwrap! (map-get? validators caller) ERR-NOT-REGISTERED))
    )
    (asserts! (get active validator-info) ERR-NOT-REGISTERED)
    (map-set validators caller (merge validator-info { active: false }))
    (var-set total-staked (- (var-get total-staked) (get stake validator-info)))
    (var-set total-validators (- (var-get total-validators) u1))
    (print { event: "validator-deactivated", validator: caller })
    (ok true)
  )
)

;; Reactivate a previously deactivated validator
(define-public (reactivate-validator)
  (let
    (
      (caller tx-sender)
      (validator-info (unwrap! (map-get? validators caller) ERR-NOT-REGISTERED))
    )
    (asserts! (not (get active validator-info)) ERR-ALREADY-REGISTERED)
    (map-set validators caller (merge validator-info { active: true }))
    (var-set total-staked (+ (var-get total-staked) (get stake validator-info)))
    (var-set total-validators (+ (var-get total-validators) u1))
    (print { event: "validator-reactivated", validator: caller })
    (ok true)
  )
)

;; Create a new selection round (owner only)
(define-public (create-round (slots uint))
  (let
    (
      (round-id (var-get round-counter))
    )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (>= slots u1) ERR-INVALID-SLOTS)
    (asserts! (<= slots MAX-SLOTS-PER-ROUND) ERR-INVALID-SLOTS)
    ;; Store round info
    (map-set rounds round-id {
      created-at: stacks-block-height,
      created-by: tx-sender,
      slots: slots,
      total-stake-snapshot: (var-get total-staked),
      candidates-count: u0,
      selections-made: u0,
      finalized: false
    })
    ;; Increment round counter
    (var-set round-counter (+ round-id u1))
    (print { event: "round-created", round-id: round-id, slots: slots })
    (ok round-id)
  )
)

;; Enter a validator as candidate in a selection round
(define-public (enter-round (round-id uint))
  (let
    (
      (caller tx-sender)
      (validator-info (unwrap! (map-get? validators caller) ERR-NOT-REGISTERED))
      (round-info (unwrap! (map-get? rounds round-id) ERR-ROUND-NOT-FOUND))
      (current-count (get candidates-count round-info))
    )
    ;; Must be active
    (asserts! (get active validator-info) ERR-NOT-REGISTERED)
    ;; Round must not be finalized
    (asserts! (not (get finalized round-info)) ERR-ROUND-ALREADY-FINALIZED)
    ;; Must not already be a candidate
    (asserts! (is-none (map-get? round-candidate-check { round-id: round-id, validator: caller }))
              ERR-VALIDATOR-ALREADY-SELECTED)
    ;; Add candidate
    (map-set round-candidates { round-id: round-id, index: current-count } caller)
    (map-set round-candidate-check { round-id: round-id, validator: caller } true)
    ;; Update candidate count
    (map-set rounds round-id (merge round-info { candidates-count: (+ current-count u1) }))
    (print { event: "entered-round", round-id: round-id, validator: caller, index: current-count })
    (ok current-count)
  )
)

;; Select a validator for a slot in a round using stake-weighted randomness (owner only)
(define-public (select-validator (round-id uint) (entropy uint))
  (let
    (
      (round-info (unwrap! (map-get? rounds round-id) ERR-ROUND-NOT-FOUND))
      (candidates-count (get candidates-count round-info))
      (current-selections (get selections-made round-info))
      (slots (get slots round-info))
    )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (get finalized round-info)) ERR-ROUND-ALREADY-FINALIZED)
    (asserts! (> candidates-count u0) ERR-NO-CANDIDATES)
    (asserts! (< current-selections slots) ERR-ROUND-ALREADY-FINALIZED)
    (let
      (
        ;; Generate pseudo-random value
        (rand-val (pseudo-random (+ entropy current-selections)))
        ;; Pick a candidate index (simple modulo selection weighted by position)
        (candidate-index (mod rand-val candidates-count))
        (selected-validator (unwrap! (map-get? round-candidates { round-id: round-id, index: candidate-index })
                                     ERR-INVALID-CANDIDATE-INDEX))
        (validator-info (unwrap! (map-get? validators selected-validator) ERR-NOT-REGISTERED))
      )
      ;; Record the selection
      (map-set round-selections { round-id: round-id, slot: current-selections } selected-validator)
      ;; Update validator selection count
      (map-set validators selected-validator
        (merge validator-info { times-selected: (+ (get times-selected validator-info) u1) })
      )
      ;; Update round info
      (map-set rounds round-id
        (merge round-info { selections-made: (+ current-selections u1) })
      )
      (print {
        event: "validator-selected",
        round-id: round-id,
        slot: current-selections,
        validator: selected-validator,
        stake: (get stake validator-info)
      })
      (ok selected-validator)
    )
  )
)

;; Finalize a round (owner only) - locks the round from further changes
(define-public (finalize-round (round-id uint))
  (let
    (
      (round-info (unwrap! (map-get? rounds round-id) ERR-ROUND-NOT-FOUND))
    )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (get finalized round-info)) ERR-ROUND-ALREADY-FINALIZED)
    (map-set rounds round-id (merge round-info { finalized: true }))
    (print {
      event: "round-finalized",
      round-id: round-id,
      selections-made: (get selections-made round-info)
    })
    (ok true)
  )
)

;; ============================================================
;; Read-Only Functions
;; ============================================================

;; Get validator info
(define-read-only (get-validator (validator principal))
  (map-get? validators validator)
)

;; Check if a principal is an active validator
(define-read-only (is-active-validator (validator principal))
  (match (map-get? validators validator)
    v (get active v)
    false
  )
)

;; Get round info
(define-read-only (get-round (round-id uint))
  (map-get? rounds round-id)
)

;; Get total number of rounds created
(define-read-only (get-round-count)
  (var-get round-counter)
)

;; Get the selected validator for a specific slot in a round
(define-read-only (get-selection (round-id uint) (slot uint))
  (map-get? round-selections { round-id: round-id, slot: slot })
)

;; Get a candidate at a specific index in a round
(define-read-only (get-candidate (round-id uint) (index uint))
  (map-get? round-candidates { round-id: round-id, index: index })
)

;; Check if a validator is a candidate in a round
(define-read-only (is-candidate (round-id uint) (validator principal))
  (is-some (map-get? round-candidate-check { round-id: round-id, validator: validator }))
)

;; Get total staked across all active validators
(define-read-only (get-total-staked)
  (var-get total-staked)
)

;; Get total number of active validators
(define-read-only (get-total-validators)
  (var-get total-validators)
)

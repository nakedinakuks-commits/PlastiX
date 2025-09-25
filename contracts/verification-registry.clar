;; PlastiX Verification Registry Contract
;; Manages verified plastic removal activities and authorized verifiers

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-ALREADY-VERIFIED (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-EXPIRED (err u106))
(define-constant ERR-INSUFFICIENT-VERIFIERS (err u107))

;; Data structures
(define-map verifiers
  { verifier: principal }
  {
    is-active: bool,
    verification-count: uint,
    registered-at: uint,
    reputation-score: uint
  }
)

(define-map removal-claims
  { claim-id: uint }
  {
    claimer: principal,
    amount-kg: uint,
    location: (string-ascii 100),
    removal-method: (string-ascii 50),
    evidence-hash: (string-ascii 64),
    submitted-at: uint,
    verified-at: (optional uint),
    verified-by: (optional principal),
    status: (string-ascii 20),
    expiry-block: uint
  }
)

(define-map verifier-assignments
  { claim-id: uint, verifier: principal }
  {
    assigned-at: uint,
    verified: bool,
    notes: (optional (string-ascii 500))
  }
)

;; Data variables
(define-data-var next-claim-id uint u1)
(define-data-var min-verifiers uint u2)
(define-data-var verification-window uint u144) ;; ~24 hours in blocks
(define-data-var total-verified-plastic uint u0)
(define-data-var total-claims uint u0)

;; Read-only functions

(define-read-only (get-verifier (verifier principal))
  (map-get? verifiers { verifier: verifier })
)

(define-read-only (get-removal-claim (claim-id uint))
  (map-get? removal-claims { claim-id: claim-id })
)

(define-read-only (get-verifier-assignment (claim-id uint) (verifier principal))
  (map-get? verifier-assignments { claim-id: claim-id, verifier: verifier })
)

(define-read-only (is-authorized-verifier (verifier principal))
  (match (map-get? verifiers { verifier: verifier })
    verifier-data (get is-active verifier-data)
    false
  )
)

(define-read-only (get-claim-status (claim-id uint))
  (match (map-get? removal-claims { claim-id: claim-id })
    claim-data (ok (get status claim-data))
    (err ERR-NOT-FOUND)
  )
)

(define-read-only (get-total-verified-plastic)
  (var-get total-verified-plastic)
)

(define-read-only (get-total-claims)
  (var-get total-claims)
)

(define-read-only (get-next-claim-id)
  (var-get next-claim-id)
)

(define-read-only (is-claim-expired (claim-id uint))
  (match (map-get? removal-claims { claim-id: claim-id })
    claim-data (> stacks-block-height (get expiry-block claim-data))
    true
  )
)

;; Administrative functions

(define-public (register-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? verifiers { verifier: verifier })) ERR-ALREADY-EXISTS)
    (map-set verifiers
      { verifier: verifier }
      {
        is-active: true,
        verification-count: u0,
        registered-at: stacks-block-height,
        reputation-score: u100
      }
    )
    (ok true)
  )
)

(define-public (deactivate-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (match (map-get? verifiers { verifier: verifier })
      verifier-data
      (begin
        (map-set verifiers
          { verifier: verifier }
          (merge verifier-data { is-active: false })
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
  )
)

(define-public (set-min-verifiers (new-min uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (> new-min u0) ERR-INVALID-AMOUNT)
    (var-set min-verifiers new-min)
    (ok true)
  )
)

(define-public (set-verification-window (new-window uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (> new-window u0) ERR-INVALID-AMOUNT)
    (var-set verification-window new-window)
    (ok true)
  )
)

;; Core functions

(define-public (submit-removal-claim 
  (amount-kg uint)
  (location (string-ascii 100))
  (removal-method (string-ascii 50))
  (evidence-hash (string-ascii 64))
)
  (let
    (
      (claim-id (var-get next-claim-id))
      (expiry (+ stacks-block-height (var-get verification-window)))
    )
    (asserts! (> amount-kg u0) ERR-INVALID-AMOUNT)
    (map-set removal-claims
      { claim-id: claim-id }
      {
        claimer: tx-sender,
        amount-kg: amount-kg,
        location: location,
        removal-method: removal-method,
        evidence-hash: evidence-hash,
        submitted-at: stacks-block-height,
        verified-at: none,
        verified-by: none,
        status: "pending",
        expiry-block: expiry
      }
    )
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims (+ (var-get total-claims) u1))
    (ok claim-id)
  )
)

(define-public (verify-removal-claim 
  (claim-id uint)
  (approved bool)
  (notes (optional (string-ascii 500)))
)
  (let
    (
      (verifier tx-sender)
    )
    (asserts! (is-authorized-verifier verifier) ERR-UNAUTHORIZED)
    (match (map-get? removal-claims { claim-id: claim-id })
      claim-data
      (begin
        (asserts! (is-eq (get status claim-data) "pending") ERR-ALREADY-VERIFIED)
        (asserts! (<= stacks-block-height (get expiry-block claim-data)) ERR-EXPIRED)
        
        ;; Record verifier assignment
        (map-set verifier-assignments
          { claim-id: claim-id, verifier: verifier }
          {
            assigned-at: stacks-block-height,
            verified: approved,
            notes: notes
          }
        )
        
        ;; Update verifier stats
        (match (map-get? verifiers { verifier: verifier })
          verifier-info
          (map-set verifiers
            { verifier: verifier }
            (merge verifier-info 
              { 
                verification-count: (+ (get verification-count verifier-info) u1),
                reputation-score: (if approved 
                  (+ (get reputation-score verifier-info) u1)
                  (get reputation-score verifier-info)
                )
              }
            )
          )
          false
        )
        
        ;; Update claim status
        (if approved
          (begin
            (map-set removal-claims
              { claim-id: claim-id }
              (merge claim-data 
                {
                  verified-at: (some stacks-block-height),
                  verified-by: (some verifier),
                  status: "verified"
                }
              )
            )
            (var-set total-verified-plastic 
              (+ (var-get total-verified-plastic) (get amount-kg claim-data))
            )
          )
          (map-set removal-claims
            { claim-id: claim-id }
            (merge claim-data { status: "rejected" })
          )
        )
        (ok approved)
      )
      ERR-NOT-FOUND
    )
  )
)

(define-public (challenge-verification (claim-id uint) (reason (string-ascii 200)))
  (match (map-get? removal-claims { claim-id: claim-id })
    claim-data
    (begin
      (asserts! (is-eq (get status claim-data) "verified") ERR-INVALID-STATUS)
      (asserts! (<= stacks-block-height (+ (unwrap-panic (get verified-at claim-data)) u144)) ERR-EXPIRED)
      (map-set removal-claims
        { claim-id: claim-id }
        (merge claim-data { status: "challenged" })
      )
      (ok true)
    )
    ERR-NOT-FOUND
  )
)

(define-public (resolve-challenge 
  (claim-id uint)
  (upheld bool)
  (resolution (string-ascii 500))
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (match (map-get? removal-claims { claim-id: claim-id })
      claim-data
      (begin
        (asserts! (is-eq (get status claim-data) "challenged") ERR-INVALID-STATUS)
        (map-set removal-claims
          { claim-id: claim-id }
          (merge claim-data 
            { 
              status: (if upheld "rejected" "verified")
            }
          )
        )
        (if upheld
          (var-set total-verified-plastic 
            (- (var-get total-verified-plastic) (get amount-kg claim-data))
          )
          true
        )
        (ok upheld)
      )
      ERR-NOT-FOUND
    )
  )
)



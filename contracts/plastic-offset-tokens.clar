;; PlastiX Plastic Offset Tokens Contract
;; SIP-010 compliant token representing verified plastic removal activities

;; (impl-trait .sip-010-trait.sip-010-trait) ;; Commented out for standalone deployment

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant TOKEN-NAME "PlastiX Offset Token")
(define-constant TOKEN-SYMBOL "PLTX")
(define-constant TOKEN-DECIMALS u6) ;; 6 decimals for precision
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-INSUFFICIENT-BALANCE (err u202))
(define-constant ERR-INVALID-AMOUNT (err u203))
(define-constant ERR-ALREADY-MINTED (err u204))
(define-constant ERR-NOT-VERIFIED (err u205))
(define-constant ERR-ALREADY-RETIRED (err u206))
(define-constant ERR-INVALID-RECIPIENT (err u207))

;; Data structures
(define-map token-balances
  { owner: principal }
  { balance: uint }
)

(define-map token-allowances
  { owner: principal, spender: principal }
  { allowance: uint }
)

(define-map token-metadata
  { token-id: uint }
  {
    claim-id: uint,
    amount-kg: uint,
    location: (string-ascii 100),
    removal-method: (string-ascii 50),
    minted-at: uint,
    minted-to: principal,
    verification-hash: (string-ascii 64),
    is-retired: bool,
    retired-at: (optional uint),
    retired-by: (optional principal)
  }
)

(define-map claim-tokens
  { claim-id: uint }
  { token-id: uint, minted: bool }
)

(define-map retirement-records
  { retirement-id: uint }
  {
    token-id: uint,
    retired-by: principal,
    retired-at: uint,
    retirement-reason: (string-ascii 200),
    plastic-amount: uint
  }
)

;; Data variables
(define-data-var next-token-id uint u1)
(define-data-var next-retirement-id uint u1)
(define-data-var total-supply uint u0)
(define-data-var total-retired uint u0)
(define-data-var verification-registry-contract principal CONTRACT-OWNER)
(define-data-var minting-enabled bool true)

;; SIP-010 Read-only functions

(define-read-only (get-name)
  (ok TOKEN-NAME)
)

(define-read-only (get-symbol)
  (ok TOKEN-SYMBOL)
)

(define-read-only (get-decimals)
  (ok TOKEN-DECIMALS)
)

(define-read-only (get-balance (account principal))
  (ok (default-to u0 (get balance (map-get? token-balances { owner: account }))))
)

(define-read-only (get-total-supply)
  (ok (var-get total-supply))
)

(define-read-only (get-token-uri (token-id uint))
  (ok none)
)

;; Additional read-only functions

(define-read-only (get-token-metadata (token-id uint))
  (map-get? token-metadata { token-id: token-id })
)

(define-read-only (get-claim-token (claim-id uint))
  (map-get? claim-tokens { claim-id: claim-id })
)

(define-read-only (get-retirement-record (retirement-id uint))
  (map-get? retirement-records { retirement-id: retirement-id })
)

(define-read-only (get-allowance (owner principal) (spender principal))
  (ok (default-to u0 (get allowance (map-get? token-allowances { owner: owner, spender: spender }))))
)

(define-read-only (get-total-retired)
  (var-get total-retired)
)

(define-read-only (get-next-token-id)
  (var-get next-token-id)
)

(define-read-only (is-token-retired (token-id uint))
  (match (map-get? token-metadata { token-id: token-id })
    token-data (get is-retired token-data)
    false
  )
)

(define-read-only (get-plastic-offset-amount (token-id uint))
  (match (map-get? token-metadata { token-id: token-id })
    token-data (ok (get amount-kg token-data))
    ERR-NOT-FOUND
  )
)

;; Administrative functions

(define-public (set-verification-registry (new-registry principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set verification-registry-contract new-registry)
    (ok true)
  )
)

(define-public (toggle-minting (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set minting-enabled enabled)
    (ok true)
  )
)

;; Core token functions

(define-public (mint-for-verified-claim
  (claim-id uint)
  (recipient principal)
  (amount-kg uint)
  (location (string-ascii 100))
  (removal-method (string-ascii 50))
  (verification-hash (string-ascii 64))
)
  (let
    (
      (token-id (var-get next-token-id))
      (token-amount (* amount-kg (pow u10 TOKEN-DECIMALS)))
    )
    (asserts! (var-get minting-enabled) ERR-UNAUTHORIZED)
    (asserts! (> amount-kg u0) ERR-INVALID-AMOUNT)
    (asserts! (is-none (map-get? claim-tokens { claim-id: claim-id })) ERR-ALREADY-MINTED)
    
    ;; TODO: Add verification check with registry contract
    ;; For now, we'll trust the caller has verified the claim
    
    ;; Mint tokens
    (map-set token-balances
      { owner: recipient }
      { balance: (+ (get-balance-uint recipient) token-amount) }
    )
    
    ;; Store token metadata
    (map-set token-metadata
      { token-id: token-id }
      {
        claim-id: claim-id,
        amount-kg: amount-kg,
        location: location,
        removal-method: removal-method,
        minted-at: stacks-block-height,
        minted-to: recipient,
        verification-hash: verification-hash,
        is-retired: false,
        retired-at: none,
        retired-by: none
      }
    )
    
    ;; Link claim to token
    (map-set claim-tokens
      { claim-id: claim-id }
      { token-id: token-id, minted: true }
    )
    
    ;; Update counters
    (var-set next-token-id (+ token-id u1))
    (var-set total-supply (+ (var-get total-supply) token-amount))
    
    (ok token-id)
  )
)

(define-public (transfer (amount uint) (from principal) (to principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq tx-sender from) (is-authorized-spender from tx-sender amount)) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= (get-balance-uint from) amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (is-eq from to)) ERR-INVALID-RECIPIENT)
    
    ;; Update balances
    (map-set token-balances
      { owner: from }
      { balance: (- (get-balance-uint from) amount) }
    )
    
    (map-set token-balances
      { owner: to }
      { balance: (+ (get-balance-uint to) amount) }
    )
    
    ;; Update allowance if spending on behalf
    (if (not (is-eq tx-sender from))
      (map-set token-allowances
        { owner: from, spender: tx-sender }
        { allowance: (- (get-allowance-uint from tx-sender) amount) }
      )
      true
    )
    
    ;; Print transfer event
    (print { 
      type: "transfer", 
      from: from, 
      to: to, 
      amount: amount,
      memo: memo
    })
    
    (ok true)
  )
)

(define-public (approve (spender principal) (amount uint))
  (begin
    (asserts! (not (is-eq tx-sender spender)) ERR-INVALID-RECIPIENT)
    (map-set token-allowances
      { owner: tx-sender, spender: spender }
      { allowance: amount }
    )
    (print {
      type: "approve",
      owner: tx-sender,
      spender: spender,
      amount: amount
    })
    (ok true)
  )
)

(define-public (retire-tokens 
  (token-ids (list 10 uint))
  (retirement-reason (string-ascii 200))
)
  (let
    (
      (retirement-id (var-get next-retirement-id))
      (total-plastic (fold + (map get-token-plastic-amount token-ids) u0))
      (total-token-amount (fold + (map get-token-amount token-ids) u0))
    )
    (asserts! (> (len token-ids) u0) ERR-INVALID-AMOUNT)
    
    ;; Verify ownership and retire each token
    (try! (fold retire-single-token token-ids (ok true)))
    
    ;; Burn tokens from sender's balance
    (map-set token-balances
      { owner: tx-sender }
      { balance: (- (get-balance-uint tx-sender) total-token-amount) }
    )
    
    ;; Record retirement
    (map-set retirement-records
      { retirement-id: retirement-id }
      {
        token-id: (default-to u0 (element-at token-ids u0)), ;; First token as reference
        retired-by: tx-sender,
        retired-at: stacks-block-height,
        retirement-reason: retirement-reason,
        plastic-amount: total-plastic
      }
    )
    
    ;; Update counters
    (var-set next-retirement-id (+ retirement-id u1))
    (var-set total-supply (- (var-get total-supply) total-token-amount))
    (var-set total-retired (+ (var-get total-retired) total-token-amount))
    
    (print {
      type: "retirement",
      retirement-id: retirement-id,
      retired-by: tx-sender,
      token-count: (len token-ids),
      plastic-amount: total-plastic,
      reason: retirement-reason
    })
    
    (ok retirement-id)
  )
)

;; Private helper functions

(define-private (get-balance-uint (account principal))
  (default-to u0 (get balance (map-get? token-balances { owner: account })))
)

(define-private (get-allowance-uint (owner principal) (spender principal))
  (default-to u0 (get allowance (map-get? token-allowances { owner: owner, spender: spender })))
)

(define-private (is-authorized-spender (owner principal) (spender principal) (amount uint))
  (>= (get-allowance-uint owner spender) amount)
)

(define-private (get-token-plastic-amount (token-id uint))
  (default-to u0 (get amount-kg (map-get? token-metadata { token-id: token-id })))
)

(define-private (get-token-amount (token-id uint))
  (* (get-token-plastic-amount token-id) (pow u10 TOKEN-DECIMALS))
)

(define-private (retire-single-token (token-id uint) (previous-result (response bool uint)))
  (match previous-result
    success
    (match (map-get? token-metadata { token-id: token-id })
      token-data
      (begin
        (asserts! (is-eq (get minted-to token-data) tx-sender) ERR-UNAUTHORIZED)
        (asserts! (not (get is-retired token-data)) ERR-ALREADY-RETIRED)
        
        ;; Mark token as retired
        (map-set token-metadata
          { token-id: token-id }
          (merge token-data 
            {
              is-retired: true,
              retired-at: (some stacks-block-height),
              retired-by: (some tx-sender)
            }
          )
        )
        (ok true)
      )
      ERR-NOT-FOUND
    )
    error (err error)
  )
)



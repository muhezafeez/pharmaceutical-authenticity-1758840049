;; Pharmaceutical Authenticity Contract
;; Track drug manufacturing, distribution, and verify authenticity at point of sale

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-DRUG-NOT-FOUND (err u402))
(define-constant ERR-BATCH-NOT-FOUND (err u403))
(define-constant ERR-INVALID-STATUS (err u404))
(define-constant ERR-ALREADY-EXISTS (err u405))
(define-constant ERR-EXPIRED-DRUG (err u406))
(define-constant ERR-RECALLED-DRUG (err u407))
(define-constant ERR-INVALID-ENTITY (err u408))
(define-constant ERR-TRANSFER-FAILED (err u409))
(define-constant ERR-VERIFICATION-FAILED (err u410))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant STATUS-MANUFACTURED u1)
(define-constant STATUS-DISTRIBUTED u2)
(define-constant STATUS-IN-TRANSIT u3)
(define-constant STATUS-DELIVERED u4)
(define-constant STATUS-SOLD u5)
(define-constant STATUS-RECALLED u6)

;; Data Variables
(define-data-var next-drug-id uint u1)
(define-data-var next-batch-id uint u1)
(define-data-var total-drugs uint u0)
(define-data-var total-batches uint u0)
(define-data-var total-recalls uint u0)

;; Data Maps
(define-map registered-entities
  { entity: principal }
  {
    entity-type: (string-ascii 50),
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    verified: bool,
    registration-date: uint
  }
)

(define-map drug-products
  { drug-id: uint }
  {
    manufacturer: principal,
    name: (string-ascii 100),
    active-ingredient: (string-ascii 100),
    strength: (string-ascii 50),
    dosage-form: (string-ascii 50),
    ndc-number: (string-ascii 20),
    approval-date: uint,
    created-at: uint
  }
)

(define-map drug-batches
  { batch-id: uint }
  {
    drug-id: uint,
    manufacturer: principal,
    batch-number: (string-ascii 50),
    manufacture-date: uint,
    expiration-date: uint,
    quantity: uint,
    status: uint,
    current-holder: principal,
    quality-checked: bool,
    created-at: uint
  }
)

(define-map supply-chain
  { batch-id: uint, transfer-index: uint }
  {
    from-entity: principal,
    to-entity: principal,
    transfer-date: uint,
    quantity: uint,
    temperature-log: (optional (string-ascii 200)),
    verification-hash: (string-ascii 64)
  }
)

(define-map batch-transfers
  { batch-id: uint }
  { transfer-count: uint }
)

(define-map authenticity-verifications
  { verification-id: uint }
  {
    batch-id: uint,
    verifier: principal,
    verification-method: (string-ascii 50),
    result: bool,
    timestamp: uint,
    location: (string-ascii 100)
  }
)

(define-map drug-recalls
  { recall-id: uint }
  {
    batch-id: uint,
    recall-reason: (string-ascii 200),
    recall-date: uint,
    recall-authority: principal,
    severity-level: uint
  }
)

(define-map quality-tests
  { batch-id: uint, test-index: uint }
  {
    test-type: (string-ascii 50),
    result: (string-ascii 20),
    test-date: uint,
    laboratory: principal,
    certificate-hash: (string-ascii 64)
  }
)

;; Private Functions
(define-private (is-registered-entity (entity principal))
  (is-some (map-get? registered-entities { entity: entity }))
)

(define-private (is-verified-entity (entity principal))
  (default-to false 
    (get verified (map-get? registered-entities { entity: entity }))
  )
)

(define-private (is-valid-status (status uint))
  (and (>= status STATUS-MANUFACTURED) (<= status STATUS-RECALLED))
)

(define-private (increment-transfer-count (batch-id uint))
  (let (
    (current-count (default-to u0 (get transfer-count (map-get? batch-transfers { batch-id: batch-id }))))
    (new-count (+ current-count u1))
  )
    (map-set batch-transfers { batch-id: batch-id } { transfer-count: new-count })
    new-count
  )
)

(define-private (get-transfer-count (batch-id uint))
  (default-to u0 (get transfer-count (map-get? batch-transfers { batch-id: batch-id })))
)

;; Public Functions
(define-public (register-entity (entity-type (string-ascii 50)) (name (string-ascii 100)) (license-number (string-ascii 50)))
  (let (
    (entity tx-sender)
    (existing-entity (map-get? registered-entities { entity: entity }))
  )
    (asserts! (is-none existing-entity) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-ENTITY)
    (asserts! (> (len license-number) u0) ERR-INVALID-ENTITY)
    
    (map-set registered-entities
      { entity: entity }
      {
        entity-type: entity-type,
        name: name,
        license-number: license-number,
        verified: false,
        registration-date: stacks-block-height
      }
    )
    
    (ok u1)
  )
)

(define-public (verify-entity (entity principal))
  (let (
    (entity-data (unwrap! (map-get? registered-entities { entity: entity }) ERR-INVALID-ENTITY))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set registered-entities
      { entity: entity }
      (merge entity-data { verified: true })
    )
    
    (ok true)
  )
)

(define-public (register-drug (name (string-ascii 100)) (active-ingredient (string-ascii 100)) (strength (string-ascii 50)) (dosage-form (string-ascii 50)) (ndc-number (string-ascii 20)))
  (let (
    (drug-id (var-get next-drug-id))
    (manufacturer tx-sender)
  )
    (asserts! (is-verified-entity manufacturer) ERR-NOT-AUTHORIZED)
    (asserts! (> (len name) u0) ERR-INVALID-ENTITY)
    (asserts! (> (len active-ingredient) u0) ERR-INVALID-ENTITY)
    
    (map-set drug-products
      { drug-id: drug-id }
      {
        manufacturer: manufacturer,
        name: name,
        active-ingredient: active-ingredient,
        strength: strength,
        dosage-form: dosage-form,
        ndc-number: ndc-number,
        approval-date: stacks-block-height,
        created-at: stacks-block-height
      }
    )
    
    (var-set next-drug-id (+ drug-id u1))
    (var-set total-drugs (+ (var-get total-drugs) u1))
    
    (ok drug-id)
  )
)

(define-public (create-batch (drug-id uint) (batch-number (string-ascii 50)) (manufacture-date uint) (expiration-date uint) (quantity uint))
  (let (
    (batch-id (var-get next-batch-id))
    (manufacturer tx-sender)
    (drug-data (unwrap! (map-get? drug-products { drug-id: drug-id }) ERR-DRUG-NOT-FOUND))
  )
    (asserts! (is-eq manufacturer (get manufacturer drug-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> quantity u0) ERR-INVALID-STATUS)
    (asserts! (> expiration-date manufacture-date) ERR-INVALID-STATUS)
    (asserts! (> (len batch-number) u0) ERR-INVALID-STATUS)
    
    (map-set drug-batches
      { batch-id: batch-id }
      {
        drug-id: drug-id,
        manufacturer: manufacturer,
        batch-number: batch-number,
        manufacture-date: manufacture-date,
        expiration-date: expiration-date,
        quantity: quantity,
        status: STATUS-MANUFACTURED,
        current-holder: manufacturer,
        quality-checked: false,
        created-at: stacks-block-height
      }
    )
    
    (var-set next-batch-id (+ batch-id u1))
    (var-set total-batches (+ (var-get total-batches) u1))
    
    (ok batch-id)
  )
)

(define-public (transfer-batch (batch-id uint) (to-entity principal) (quantity uint) (temperature-log (optional (string-ascii 200))))
  (let (
    (batch-data (unwrap! (map-get? drug-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    (from-entity tx-sender)
    (transfer-index (increment-transfer-count batch-id))
    (verification-hash (unwrap-panic (as-max-len? (concat "transfer-" (int-to-ascii transfer-index)) u64)))
  )
    (asserts! (is-eq from-entity (get current-holder batch-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-verified-entity to-entity) ERR-INVALID-ENTITY)
    (asserts! (not (is-eq (get status batch-data) STATUS-RECALLED)) ERR-RECALLED-DRUG)
    (asserts! (<= quantity (get quantity batch-data)) ERR-INVALID-STATUS)
    
    ;; Record transfer in supply chain
    (map-set supply-chain
      { batch-id: batch-id, transfer-index: transfer-index }
      {
        from-entity: from-entity,
        to-entity: to-entity,
        transfer-date: stacks-block-height,
        quantity: quantity,
        temperature-log: temperature-log,
        verification-hash: verification-hash
      }
    )
    
    ;; Update batch holder and status
    (map-set drug-batches
      { batch-id: batch-id }
      (merge batch-data {
        current-holder: to-entity,
        status: STATUS-IN-TRANSIT
      })
    )
    
    (ok transfer-index)
  )
)

(define-public (confirm-receipt (batch-id uint))
  (let (
    (batch-data (unwrap! (map-get? drug-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    (recipient tx-sender)
  )
    (asserts! (is-eq recipient (get current-holder batch-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status batch-data) STATUS-IN-TRANSIT) ERR-INVALID-STATUS)
    
    (map-set drug-batches
      { batch-id: batch-id }
      (merge batch-data { status: STATUS-DELIVERED })
    )
    
    (ok true)
  )
)

(define-public (verify-authenticity (batch-id uint) (verification-method (string-ascii 50)) (location (string-ascii 100)))
  (let (
    (batch-data (unwrap! (map-get? drug-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    (verifier tx-sender)
    (verification-id (+ (var-get next-batch-id) stacks-block-height))
    (is-authentic (and (not (is-eq (get status batch-data) STATUS-RECALLED))
                       (> (get expiration-date batch-data) stacks-block-height)))
  )
    (asserts! (is-verified-entity verifier) ERR-NOT-AUTHORIZED)
    
    (map-set authenticity-verifications
      { verification-id: verification-id }
      {
        batch-id: batch-id,
        verifier: verifier,
        verification-method: verification-method,
        result: is-authentic,
        timestamp: stacks-block-height,
        location: location
      }
    )
    
    (ok is-authentic)
  )
)

(define-public (initiate-recall (batch-id uint) (recall-reason (string-ascii 200)) (severity-level uint))
  (let (
    (batch-data (unwrap! (map-get? drug-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    (recall-authority tx-sender)
    (recall-id (+ (var-get total-recalls) u1))
  )
    (asserts! (or (is-eq recall-authority CONTRACT-OWNER) 
                  (is-eq recall-authority (get manufacturer batch-data))) ERR-NOT-AUTHORIZED)
    (asserts! (> (len recall-reason) u0) ERR-INVALID-STATUS)
    
    ;; Record recall
    (map-set drug-recalls
      { recall-id: recall-id }
      {
        batch-id: batch-id,
        recall-reason: recall-reason,
        recall-date: stacks-block-height,
        recall-authority: recall-authority,
        severity-level: severity-level
      }
    )
    
    ;; Update batch status
    (map-set drug-batches
      { batch-id: batch-id }
      (merge batch-data { status: STATUS-RECALLED })
    )
    
    (var-set total-recalls recall-id)
    
    (ok recall-id)
  )
)

(define-public (record-quality-test (batch-id uint) (test-type (string-ascii 50)) (result (string-ascii 20)) (certificate-hash (string-ascii 64)))
  (let (
    (batch-data (unwrap! (map-get? drug-batches { batch-id: batch-id }) ERR-BATCH-NOT-FOUND))
    (laboratory tx-sender)
    (test-index (get-transfer-count batch-id))
  )
    (asserts! (is-verified-entity laboratory) ERR-NOT-AUTHORIZED)
    (asserts! (> (len test-type) u0) ERR-INVALID-STATUS)
    
    (map-set quality-tests
      { batch-id: batch-id, test-index: test-index }
      {
        test-type: test-type,
        result: result,
        test-date: stacks-block-height,
        laboratory: laboratory,
        certificate-hash: certificate-hash
      }
    )
    
    ;; Update quality check status if test passed
    (if (is-eq result "PASS")
      (map-set drug-batches
        { batch-id: batch-id }
        (merge batch-data { quality-checked: true })
      )
      true
    )
    
    (ok test-index)
  )
)

;; Read-only Functions
(define-read-only (get-entity (entity principal))
  (map-get? registered-entities { entity: entity })
)

(define-read-only (get-drug (drug-id uint))
  (map-get? drug-products { drug-id: drug-id })
)

(define-read-only (get-batch (batch-id uint))
  (map-get? drug-batches { batch-id: batch-id })
)

(define-read-only (get-supply-chain-transfer (batch-id uint) (transfer-index uint))
  (map-get? supply-chain { batch-id: batch-id, transfer-index: transfer-index })
)

(define-read-only (get-verification (verification-id uint))
  (map-get? authenticity-verifications { verification-id: verification-id })
)

(define-read-only (get-recall (recall-id uint))
  (map-get? drug-recalls { recall-id: recall-id })
)

(define-read-only (get-quality-test (batch-id uint) (test-index uint))
  (map-get? quality-tests { batch-id: batch-id, test-index: test-index })
)

(define-read-only (get-system-stats)
  {
    total-drugs: (var-get total-drugs),
    total-batches: (var-get total-batches),
    total-recalls: (var-get total-recalls),
    next-drug-id: (var-get next-drug-id),
    next-batch-id: (var-get next-batch-id)
  }
)

(define-read-only (is-batch-authentic (batch-id uint))
  (match (map-get? drug-batches { batch-id: batch-id })
    batch-data
    (and (not (is-eq (get status batch-data) STATUS-RECALLED))
         (> (get expiration-date batch-data) stacks-block-height)
         (get quality-checked batch-data))
    false
  )
)


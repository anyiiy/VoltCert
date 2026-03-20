;; VoltCert - Renewable Energy Certificate Registry
;; Proves a megawatt-hour of clean energy is real and not double-counted.
;; Each certificate represents 1 MWh of verifiable renewable electricity generation.

;; ============================================================
;; ERRORS
;; ============================================================

(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-ALREADY-REGISTERED    (err u101))
(define-constant ERR-NOT-REGISTERED        (err u102))
(define-constant ERR-CERT-NOT-FOUND        (err u103))
(define-constant ERR-CERT-ALREADY-RETIRED  (err u104))
(define-constant ERR-CERT-ALREADY-TRANSFERRED (err u105))
(define-constant ERR-NOT-CERT-OWNER        (err u106))
(define-constant ERR-INVALID-ENERGY-TYPE   (err u107))
(define-constant ERR-INVALID-MWH           (err u108))
(define-constant ERR-INVALID-RECIPIENT     (err u109))
(define-constant ERR-GENERATOR-SUSPENDED   (err u110))
(define-constant ERR-BATCH-TOO-LARGE       (err u111))
(define-constant ERR-CERT-NOT-ACTIVE       (err u112))
(define-constant ERR-ALREADY-APPROVED      (err u113))
(define-constant ERR-APPROVAL-NOT-FOUND    (err u114))
(define-constant ERR-CANNOT-SELF-TRANSFER  (err u115))

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Certificate status codes
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-RETIRED   u2)
(define-constant STATUS-CANCELLED u3)

;; Energy source type codes
(define-constant ENERGY-SOLAR   u1)
(define-constant ENERGY-WIND    u2)
(define-constant ENERGY-HYDRO   u3)
(define-constant ENERGY-GEO     u4) ;; Geothermal
(define-constant ENERGY-BIO     u5) ;; Biomass / Biogas
(define-constant ENERGY-TIDAL   u6)
(define-constant ENERGY-OTHER   u7)

;; Max MWh per single certificate issuance
(define-constant MAX-MWH-PER-CERT u1000000)

;; Max certificates per batch mint
(define-constant MAX-BATCH-SIZE u50)

;; ============================================================
;; DATA VARS
;; ============================================================

;; Total certificates ever issued (also serves as next-cert-id)
(define-data-var total-certs-issued uint u0)

;; Total MWh represented by all active (non-retired, non-cancelled) certs
(define-data-var total-active-mwh uint u0)

;; Total MWh retired (consumed / offset claims locked in)
(define-data-var total-retired-mwh uint u0)

;; Pause switch - owner can halt issuance in emergency
(define-data-var contract-paused bool false)

;; Temporary storage for batch-mint parameters (Clarity has no closures)
(define-data-var batch-generator    principal CONTRACT-OWNER)
(define-data-var batch-energy-type  uint u0)
(define-data-var batch-vintage-year uint u0)
(define-data-var batch-location     (string-ascii 120) "")

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Registered energy generators
;; Only registered generators may have certificates minted on their behalf.
(define-map generators
  { generator: principal }
  {
    name:        (string-ascii 80),
    location:    (string-ascii 120),
    energy-type: uint,
    active:      bool,
    registered-at: uint,
    total-mwh-issued: uint
  }
)

;; Approved certificate auditors - principals allowed to call mint
(define-map auditors
  { auditor: principal }
  { approved-at: uint, active: bool }
)

;; The certificate ledger
(define-map certificates
  { cert-id: uint }
  {
    generator:    principal,   ;; energy producer
    owner:        principal,   ;; current holder
    mwh:          uint,        ;; megawatt-hours represented
    energy-type:  uint,        ;; one of the ENERGY-* constants
    vintage-year: uint,        ;; year the energy was generated
    location:     (string-ascii 120),
    status:       uint,        ;; STATUS-ACTIVE / STATUS-RETIRED / STATUS-CANCELLED
    issued-at:    uint,        ;; stacks block height at issuance
    retired-at:   uint,        ;; block height when retired (0 if not retired)
    retire-memo:  (string-ascii 160), ;; optional note recorded at retirement
    auditor:      principal    ;; who minted / attested this cert
  }
)

;; Index: owner -> list of cert-ids they hold (up to 500 per holder)
(define-map owner-cert-ids
  { owner: principal }
  { cert-ids: (list 500 uint) }
)

;; Index: generator -> cumulative MWh per vintage year
(define-map generator-vintage-mwh
  { generator: principal, vintage-year: uint }
  { total-mwh: uint }
)

;; Operator approvals: cert owner can approve another principal to transfer on their behalf
(define-map operator-approvals
  { owner: principal, operator: principal }
  { approved: bool }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-auditor (who principal))
  (match (map-get? auditors { auditor: who })
    entry (get active entry)
    false
  )
)

(define-private (is-valid-energy-type (energy-type uint))
  (or
    (is-eq energy-type ENERGY-SOLAR)
    (is-eq energy-type ENERGY-WIND)
    (is-eq energy-type ENERGY-HYDRO)
    (is-eq energy-type ENERGY-GEO)
    (is-eq energy-type ENERGY-BIO)
    (is-eq energy-type ENERGY-TIDAL)
    (is-eq energy-type ENERGY-OTHER)
  )
)

(define-private (next-cert-id)
  (let ((current (var-get total-certs-issued)))
    (var-set total-certs-issued (+ current u1))
    (+ current u1)
  )
)

;; Append cert-id to an owner's index list
(define-private (add-cert-to-owner-index (owner principal) (cert-id uint))
  (let (
    (current-ids (default-to
      { cert-ids: (list) }
      (map-get? owner-cert-ids { owner: owner })
    ))
  )
    (map-set owner-cert-ids
      { owner: owner }
      { cert-ids: (unwrap-panic (as-max-len?
          (append (get cert-ids current-ids) cert-id)
          u500
        ))
      }
    )
  )
)

;; Increment generator vintage MWh tracking
(define-private (add-generator-vintage-mwh (generator principal) (vintage-year uint) (mwh uint))
  (let (
    (current (default-to
      { total-mwh: u0 }
      (map-get? generator-vintage-mwh { generator: generator, vintage-year: vintage-year })
    ))
  )
    (map-set generator-vintage-mwh
      { generator: generator, vintage-year: vintage-year }
      { total-mwh: (+ (get total-mwh current) mwh) }
    )
  )
)

;; Core issuance logic used by both mint and batch-mint
(define-private (issue-cert
    (generator    principal)
    (recipient    principal)
    (mwh          uint)
    (energy-type  uint)
    (vintage-year uint)
    (location     (string-ascii 120))
  )
  (let ((cert-id (next-cert-id)))
    (map-set certificates
      { cert-id: cert-id }
      {
        generator:    generator,
        owner:        recipient,
        mwh:          mwh,
        energy-type:  energy-type,
        vintage-year: vintage-year,
        location:     location,
        status:       STATUS-ACTIVE,
        issued-at:    stacks-block-height,
        retired-at:   u0,
        retire-memo:  "",
        auditor:      tx-sender
      }
    )
    (add-cert-to-owner-index recipient cert-id)
    (add-generator-vintage-mwh generator vintage-year mwh)
    (var-set total-active-mwh (+ (var-get total-active-mwh) mwh))
    cert-id
  )
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

;; Pause or unpause the contract
(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (var-set contract-paused paused)
    (ok paused)
  )
)

;; Add an auditor who is allowed to mint certificates
(define-public (add-auditor (auditor principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts!
      (is-none (map-get? auditors { auditor: auditor }))
      ERR-ALREADY-APPROVED
    )
    (map-set auditors
      { auditor: auditor }
      { approved-at: stacks-block-height, active: true }
    )
    (ok true)
  )
)

;; Deactivate an auditor
(define-public (remove-auditor (auditor principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts!
      (is-some (map-get? auditors { auditor: auditor }))
      ERR-APPROVAL-NOT-FOUND
    )
    (map-set auditors
      { auditor: auditor }
      { approved-at: stacks-block-height, active: false }
    )
    (ok true)
  )
)

;; Register a renewable energy generator
(define-public (register-generator
    (generator   principal)
    (name        (string-ascii 80))
    (location    (string-ascii 120))
    (energy-type uint)
  )
  (begin
    (asserts! (or (is-owner) (is-auditor tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? generators { generator: generator })) ERR-ALREADY-REGISTERED)
    (asserts! (is-valid-energy-type energy-type) ERR-INVALID-ENERGY-TYPE)
    (map-set generators
      { generator: generator }
      {
        name:             name,
        location:         location,
        energy-type:      energy-type,
        active:           true,
        registered-at:    stacks-block-height,
        total-mwh-issued: u0
      }
    )
    (ok true)
  )
)

;; Suspend or reactivate a generator
(define-public (set-generator-status (generator principal) (active bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? generators { generator: generator })
      entry
        (begin
          (map-set generators
            { generator: generator }
            (merge entry { active: active })
          )
          (ok true)
        )
      ERR-NOT-REGISTERED
    )
  )
)

;; ============================================================
;; CERTIFICATE ISSUANCE
;; ============================================================

;; Mint a single certificate
;; Only approved auditors (or the owner) may call this.
(define-public (mint
    (generator    principal)
    (recipient    principal)
    (mwh          uint)
    (energy-type  uint)
    (vintage-year uint)
    (location     (string-ascii 120))
  )
  (let (
    (gen-entry (unwrap! (map-get? generators { generator: generator }) ERR-NOT-REGISTERED))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-owner) (is-auditor tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (get active gen-entry) ERR-GENERATOR-SUSPENDED)
    (asserts! (is-valid-energy-type energy-type) ERR-INVALID-ENERGY-TYPE)
    (asserts! (and (> mwh u0) (<= mwh MAX-MWH-PER-CERT)) ERR-INVALID-MWH)
    (asserts! (not (is-eq recipient (as-contract tx-sender))) ERR-INVALID-RECIPIENT)

    ;; Update generator total
    (map-set generators
      { generator: generator }
      (merge gen-entry { total-mwh-issued: (+ (get total-mwh-issued gen-entry) mwh) })
    )

    (ok (issue-cert generator recipient mwh energy-type vintage-year location))
  )
)

;; Named helper used by batch-mint's `map` call - reads shared batch vars
(define-private (issue-cert-from-entry (entry { recipient: principal, mwh: uint }))
  (issue-cert
    (var-get batch-generator)
    (get recipient entry)
    (get mwh entry)
    (var-get batch-energy-type)
    (var-get batch-vintage-year)
    (var-get batch-location)
  )
)

;; Batch mint up to MAX-BATCH-SIZE certificates in one call.
;; All certs share the same generator, energy-type, vintage-year, and location;
;; each entry in the list specifies a (recipient, mwh) pair.
(define-public (batch-mint
    (generator    principal)
    (energy-type  uint)
    (vintage-year uint)
    (location     (string-ascii 120))
    (entries      (list 50 { recipient: principal, mwh: uint }))
  )
  (let (
    (gen-entry (unwrap! (map-get? generators { generator: generator }) ERR-NOT-REGISTERED))
    (entry-count (len entries))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-owner) (is-auditor tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (get active gen-entry) ERR-GENERATOR-SUSPENDED)
    (asserts! (is-valid-energy-type energy-type) ERR-INVALID-ENERGY-TYPE)
    (asserts! (and (> entry-count u0) (<= entry-count MAX-BATCH-SIZE)) ERR-BATCH-TOO-LARGE)

    ;; Store batch context so the named helper can access it (no closures in Clarity)
    (var-set batch-generator    generator)
    (var-set batch-energy-type  energy-type)
    (var-set batch-vintage-year vintage-year)
    (var-set batch-location     location)

    (ok (map issue-cert-from-entry entries))
  )
)

;; ============================================================
;; CERTIFICATE TRANSFER
;; ============================================================

;; Approve an operator to transfer certificates on behalf of the caller
(define-public (set-operator-approval (operator principal) (approved bool))
  (begin
    (asserts! (not (is-eq operator tx-sender)) ERR-CANNOT-SELF-TRANSFER)
    (map-set operator-approvals
      { owner: tx-sender, operator: operator }
      { approved: approved }
    )
    (ok true)
  )
)

;; Internal transfer helper - updates cert owner field
(define-private (do-transfer (cert-id uint) (new-owner principal))
  (match (map-get? certificates { cert-id: cert-id })
    cert
      (begin
        (map-set certificates
          { cert-id: cert-id }
          (merge cert { owner: new-owner })
        )
        (add-cert-to-owner-index new-owner cert-id)
        (ok true)
      )
    ERR-CERT-NOT-FOUND
  )
)

;; Transfer a certificate to a new owner.
;; Caller must be the current owner or an approved operator.
(define-public (transfer (cert-id uint) (new-owner principal))
  (let (
    (cert (unwrap! (map-get? certificates { cert-id: cert-id }) ERR-CERT-NOT-FOUND))
    (current-owner (get owner cert))
  )
    (asserts! (is-eq (get status cert) STATUS-ACTIVE) ERR-CERT-NOT-ACTIVE)
    (asserts! (not (is-eq new-owner current-owner)) ERR-CANNOT-SELF-TRANSFER)
    (asserts!
      (or
        (is-eq tx-sender current-owner)
        (default-to false
          (get approved
            (map-get? operator-approvals { owner: current-owner, operator: tx-sender })
          )
        )
      )
      ERR-NOT-CERT-OWNER
    )
    (do-transfer cert-id new-owner)
  )
)

;; ============================================================
;; CERTIFICATE RETIREMENT
;; ============================================================

;; Retire a certificate - permanently locks in the clean energy claim.
;; Only the current owner may retire.
;; Once retired, the cert cannot be transferred or retired again.
(define-public (retire (cert-id uint) (memo (string-ascii 160)))
  (let (
    (cert (unwrap! (map-get? certificates { cert-id: cert-id }) ERR-CERT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner cert)) ERR-NOT-CERT-OWNER)
    (asserts! (is-eq (get status cert) STATUS-ACTIVE) ERR-CERT-NOT-ACTIVE)

    (map-set certificates
      { cert-id: cert-id }
      (merge cert {
        status:     STATUS-RETIRED,
        retired-at: stacks-block-height,
        retire-memo: memo
      })
    )
    (var-set total-active-mwh
      (- (var-get total-active-mwh) (get mwh cert))
    )
    (var-set total-retired-mwh
      (+ (var-get total-retired-mwh) (get mwh cert))
    )
    (ok true)
  )
)

;; Cancel a certificate - admin-only emergency action; does not count as retirement
(define-public (cancel (cert-id uint))
  (let (
    (cert (unwrap! (map-get? certificates { cert-id: cert-id }) ERR-CERT-NOT-FOUND))
  )
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status cert) STATUS-ACTIVE) ERR-CERT-NOT-ACTIVE)

    (map-set certificates
      { cert-id: cert-id }
      (merge cert {
        status:     STATUS-CANCELLED,
        retired-at: stacks-block-height,
        retire-memo: "cancelled-by-admin"
      })
    )
    (var-set total-active-mwh
      (- (var-get total-active-mwh) (get mwh cert))
    )
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

;; Get full certificate details
(define-read-only (get-certificate (cert-id uint))
  (map-get? certificates { cert-id: cert-id })
)

;; Check the status of a certificate
(define-read-only (get-cert-status (cert-id uint))
  (match (map-get? certificates { cert-id: cert-id })
    cert (ok (get status cert))
    ERR-CERT-NOT-FOUND
  )
)

;; Check whether a specific certificate is active (not retired or cancelled)
(define-read-only (is-cert-active (cert-id uint))
  (match (map-get? certificates { cert-id: cert-id })
    cert (is-eq (get status cert) STATUS-ACTIVE)
    false
  )
)

;; Get the current owner of a certificate
(define-read-only (get-cert-owner (cert-id uint))
  (match (map-get? certificates { cert-id: cert-id })
    cert (ok (get owner cert))
    ERR-CERT-NOT-FOUND
  )
)

;; Get all cert IDs held by an address (including already-retired ones in their history)
(define-read-only (get-owner-certs (owner principal))
  (default-to
    { cert-ids: (list) }
    (map-get? owner-cert-ids { owner: owner })
  )
)

;; Get generator profile
(define-read-only (get-generator (generator principal))
  (map-get? generators { generator: generator })
)

;; Get auditor status
(define-read-only (get-auditor (auditor principal))
  (map-get? auditors { auditor: auditor })
)

;; Get cumulative MWh issued by a generator in a given vintage year
(define-read-only (get-generator-vintage-mwh (generator principal) (vintage-year uint))
  (default-to
    { total-mwh: u0 }
    (map-get? generator-vintage-mwh { generator: generator, vintage-year: vintage-year })
  )
)

;; Check if an operator is approved by an owner
(define-read-only (is-operator-approved (owner principal) (operator principal))
  (default-to false
    (get approved
      (map-get? operator-approvals { owner: owner, operator: operator })
    )
  )
)

;; Global registry statistics
(define-read-only (get-registry-stats)
  {
    total-certs-issued:  (var-get total-certs-issued),
    total-active-mwh:    (var-get total-active-mwh),
    total-retired-mwh:   (var-get total-retired-mwh),
    contract-paused:     (var-get contract-paused)
  }
)

;; Resolve a numeric energy-type code to a human-readable ASCII label
(define-read-only (energy-type-label (energy-type uint))
  (if (is-eq energy-type ENERGY-SOLAR)  "solar"
  (if (is-eq energy-type ENERGY-WIND)   "wind"
  (if (is-eq energy-type ENERGY-HYDRO)  "hydro"
  (if (is-eq energy-type ENERGY-GEO)    "geothermal"
  (if (is-eq energy-type ENERGY-BIO)    "biomass"
  (if (is-eq energy-type ENERGY-TIDAL)  "tidal"
  (if (is-eq energy-type ENERGY-OTHER)  "other"
    "unknown"
  )))))))
)

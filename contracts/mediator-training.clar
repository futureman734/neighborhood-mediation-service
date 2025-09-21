;; Neighborhood Mediation Service - Mediator Training Contract
;; Track mediator training certification and continuing education requirements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-insufficient-training (err u105))
(define-constant err-certification-expired (err u106))
(define-constant err-invalid-hours (err u107))

;; Data Variables
(define-data-var next-mediator-id uint u1)
(define-data-var next-training-record-id uint u1)
(define-data-var next-specialization-id uint u1)
(define-data-var minimum-training-hours uint u40) ;; 40 hours minimum initial training
(define-data-var annual-ce-hours uint u12) ;; 12 hours continuing education per year
(define-data-var certification-period uint u31536000) ;; 1 year in seconds

;; Data Maps
(define-map mediators
  { mediator-id: uint }
  {
    principal: principal,
    name: (string-ascii 50),
    contact-info: (string-ascii 100),
    registration-date: uint,
    certification-status: (string-ascii 20), ;; "pending", "certified", "expired", "suspended"
    certification-date: (optional uint),
    expiry-date: (optional uint),
    total-training-hours: uint,
    annual-ce-hours: uint,
    active: bool,
    cases-handled: uint,
    success-rate: uint,
    community-rating: uint
  }
)

(define-map mediator-by-principal
  { principal: principal }
  { mediator-id: uint }
)

(define-map training-records
  { record-id: uint }
  {
    mediator-id: uint,
    training-type: (string-ascii 30), ;; "initial", "continuing", "specialization"
    program-name: (string-ascii 100),
    training-provider: (string-ascii 100),
    hours-completed: uint,
    completion-date: uint,
    certificate-hash: (optional (buff 32)),
    verified: bool,
    verified-by: (optional principal),
    verification-date: (optional uint)
  }
)

(define-map specializations
  { specialization-id: uint }
  {
    mediator-id: uint,
    specialization-type: (string-ascii 50), ;; "property", "noise", "pets", "family", "commercial"
    description: (string-ascii 200),
    certification-date: uint,
    training-hours: uint,
    cases-handled: uint,
    success-rate: uint,
    active: bool
  }
)

(define-map mediator-availability
  { mediator-id: uint, time-period: uint }
  {
    available: bool,
    max-cases: uint,
    current-cases: uint,
    preferred-dispute-types: (list 5 (string-ascii 30)),
    updated-at: uint
  }
)

(define-map performance-reviews
  { review-id: uint }
  {
    mediator-id: uint,
    reviewer: principal,
    review-date: uint,
    case-id: uint,
    rating: uint, ;; 1-5 scale
    feedback: (optional (string-ascii 300)),
    recommendation: (string-ascii 20), ;; "continue", "additional-training", "suspension"
    improvement-areas: (optional (string-ascii 200))
  }
)

(define-map training-providers
  { provider-id: uint }
  {
    name: (string-ascii 100),
    accreditation: (string-ascii 100),
    contact-info: (string-ascii 100),
    approved: bool,
    approval-date: uint,
    programs-offered: (list 10 (string-ascii 50))
  }
)

;; Data Variables for ID tracking
(define-data-var next-review-id uint u1)
(define-data-var next-provider-id uint u1)

;; Public Functions

;; Register as a mediator
(define-public (register-mediator (name (string-ascii 50)) (contact-info (string-ascii 100)))
  (let
    (
      (mediator-id (var-get next-mediator-id))
      (current-time u1000000)
    )
    (asserts! (is-none (map-get? mediator-by-principal {principal: tx-sender})) err-already-exists)
    
    ;; Create mediator record
    (map-set mediators
      {mediator-id: mediator-id}
      {
        principal: tx-sender,
        name: name,
        contact-info: contact-info,
        registration-date: current-time,
        certification-status: "pending",
        certification-date: none,
        expiry-date: none,
        total-training-hours: u0,
        annual-ce-hours: u0,
        active: true,
        cases-handled: u0,
        success-rate: u0,
        community-rating: u0
      }
    )
    
    ;; Map principal to mediator ID
    (map-set mediator-by-principal
      {principal: tx-sender}
      {mediator-id: mediator-id}
    )
    
    ;; Increment mediator ID counter
    (var-set next-mediator-id (+ mediator-id u1))
    
    (ok mediator-id)
  )
)

;; Submit training certificate
(define-public (submit-training-certificate (program-name (string-ascii 100)) (training-provider (string-ascii 100)) (hours-completed uint) (completion-date uint) (certificate-hash (optional (buff 32))))
  (let
    (
      (record-id (var-get next-training-record-id))
      (mediator-data (unwrap! (get-mediator-by-principal tx-sender) err-not-found))
      (mediator-id (unwrap! (get mediator-id (map-get? mediator-by-principal {principal: tx-sender})) err-not-found))
    )
    (asserts! (get active mediator-data) err-unauthorized)
    (asserts! (> hours-completed u0) err-invalid-hours)
    
    ;; Determine training type based on current status and hours
    (let
      (
        (training-type (if (is-eq (get certification-status mediator-data) "pending")
          "initial"
          "continuing"
        ))
      )
      ;; Create training record
      (map-set training-records
        {record-id: record-id}
        {
          mediator-id: mediator-id,
          training-type: training-type,
          program-name: program-name,
          training-provider: training-provider,
          hours-completed: hours-completed,
          completion-date: completion-date,
          certificate-hash: certificate-hash,
          verified: false,
          verified-by: none,
          verification-date: none
        }
      )
      
      ;; Update mediator training hours
      (map-set mediators
        {mediator-id: mediator-id}
        (merge mediator-data {
          total-training-hours: (+ (get total-training-hours mediator-data) hours-completed),
          annual-ce-hours: (if (is-eq training-type "continuing")
            (+ (get annual-ce-hours mediator-data) hours-completed)
            (get annual-ce-hours mediator-data)
          )
        })
      )
      
      ;; Increment record ID
      (var-set next-training-record-id (+ record-id u1))
      
      (ok record-id)
    )
  )
)

;; Verify training certificate (admin function)
(define-public (verify-training-certificate (record-id uint) (approved bool))
  (let
    (
      (record (unwrap! (map-get? training-records {record-id: record-id}) err-not-found))
      (current-time u1000000)
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Update training record
    (map-set training-records
      {record-id: record-id}
      (merge record {
        verified: approved,
        verified-by: (some tx-sender),
        verification-date: (some current-time)
      })
    )
    
    ;; If approved, check if mediator now qualifies for certification
    (if approved
      (begin 
        (unwrap-panic (check-certification-eligibility (get mediator-id record)))
        (ok approved)
      )
      (ok approved)
    )
  )
)

;; Add specialization
(define-public (add-specialization (specialization-type (string-ascii 50)) (description (string-ascii 200)) (training-hours uint))
  (let
    (
      (specialization-id (var-get next-specialization-id))
      (current-time u1000000)
      (mediator-data (unwrap! (get-mediator-by-principal tx-sender) err-not-found))
      (mediator-id (unwrap! (get mediator-id (map-get? mediator-by-principal {principal: tx-sender})) err-not-found))
    )
    (asserts! (is-eq (get certification-status mediator-data) "certified") err-insufficient-training)
    (asserts! (> training-hours u0) err-invalid-hours)
    
    ;; Create specialization record
    (map-set specializations
      {specialization-id: specialization-id}
      {
        mediator-id: mediator-id,
        specialization-type: specialization-type,
        description: description,
        certification-date: current-time,
        training-hours: training-hours,
        cases-handled: u0,
        success-rate: u0,
        active: true
      }
    )
    
    ;; Increment specialization ID
    (var-set next-specialization-id (+ specialization-id u1))
    
    (ok specialization-id)
  )
)

;; Renew certification
(define-public (renew-certification)
  (let
    (
      (mediator-data (unwrap! (get-mediator-by-principal tx-sender) err-not-found))
      (mediator-id (unwrap! (get mediator-id (map-get? mediator-by-principal {principal: tx-sender})) err-not-found))
      (current-time u1000000)
    )
    (asserts! (or (is-eq (get certification-status mediator-data) "certified") 
                  (is-eq (get certification-status mediator-data) "expired")) err-invalid-status)
    (asserts! (>= (get annual-ce-hours mediator-data) (var-get annual-ce-hours)) err-insufficient-training)
    
    ;; Update certification
    (map-set mediators
      {mediator-id: mediator-id}
      (merge mediator-data {
        certification-status: "certified",
        certification-date: (some current-time),
        expiry-date: (some (+ current-time (var-get certification-period))),
        annual-ce-hours: u0 ;; Reset for new year
      })
    )
    
    (ok true)
  )
)

;; Set availability
(define-public (set-availability (time-period uint) (available bool) (max-cases uint) (preferred-dispute-types (list 5 (string-ascii 30))))
  (let
    (
      (mediator-data (unwrap! (get-mediator-by-principal tx-sender) err-not-found))
      (mediator-id (unwrap! (get mediator-id (map-get? mediator-by-principal {principal: tx-sender})) err-not-found))
      (current-time u1000000)
    )
    (asserts! (is-eq (get certification-status mediator-data) "certified") err-unauthorized)
    
    ;; Update availability
    (map-set mediator-availability
      {mediator-id: mediator-id, time-period: time-period}
      {
        available: available,
        max-cases: max-cases,
        current-cases: u0, ;; Reset current cases count
        preferred-dispute-types: preferred-dispute-types,
        updated-at: current-time
      }
    )
    
    (ok true)
  )
)

;; Submit performance review
(define-public (submit-performance-review (mediator-id uint) (case-id uint) (rating uint) (feedback (optional (string-ascii 300))) (recommendation (string-ascii 20)))
  (let
    (
      (review-id (var-get next-review-id))
      (current-time u1000000)
      (mediator (unwrap! (map-get? mediators {mediator-id: mediator-id}) err-not-found))
    )
    (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-status)
    (asserts! (or (is-eq recommendation "continue") 
                  (or (is-eq recommendation "additional-training") 
                      (is-eq recommendation "suspension"))) err-invalid-status)
    
    ;; Create performance review
    (map-set performance-reviews
      {review-id: review-id}
      {
        mediator-id: mediator-id,
        reviewer: tx-sender,
        review-date: current-time,
        case-id: case-id,
        rating: rating,
        feedback: feedback,
        recommendation: recommendation,
        improvement-areas: none
      }
    )
    
    ;; Update mediator rating
    (try! (update-mediator-rating mediator-id rating))
    
    ;; Handle recommendations
    (if (is-eq recommendation "suspension")
      (unwrap-panic (suspend-mediator mediator-id))
      true
    )
    
    ;; Increment review ID
    (var-set next-review-id (+ review-id u1))
    
    (ok review-id)
  )
)

;; Private Helper Functions

(define-private (check-certification-eligibility (mediator-id uint))
  (let
    (
      (mediator (unwrap! (map-get? mediators {mediator-id: mediator-id}) err-not-found))
      (current-time u1000000)
    )
    (if (and (>= (get total-training-hours mediator) (var-get minimum-training-hours))
             (is-eq (get certification-status mediator) "pending"))
      (begin
        ;; Grant certification
        (map-set mediators
          {mediator-id: mediator-id}
          (merge mediator {
            certification-status: "certified",
            certification-date: (some current-time),
            expiry-date: (some (+ current-time (var-get certification-period)))
          })
        )
        (ok true)
      )
      (ok false)
    )
  )
)

(define-private (get-mediator-by-principal (mediator-principal principal))
  (match (map-get? mediator-by-principal {principal: mediator-principal})
    mediator-ref (map-get? mediators {mediator-id: (get mediator-id mediator-ref)})
    none
  )
)

(define-private (update-mediator-rating (mediator-id uint) (new-rating uint))
  (let
    (
      (mediator (unwrap! (map-get? mediators {mediator-id: mediator-id}) err-not-found))
      (current-rating (get community-rating mediator))
      (cases-handled (get cases-handled mediator))
      (updated-rating (if (is-eq current-rating u0)
        new-rating
        (/ (+ (* current-rating cases-handled) new-rating) (+ cases-handled u1))
      ))
    )
    (map-set mediators
      {mediator-id: mediator-id}
      (merge mediator {community-rating: updated-rating})
    )
    (ok true)
  )
)

(define-private (suspend-mediator (mediator-id uint))
  (let
    (
      (mediator (unwrap! (map-get? mediators {mediator-id: mediator-id}) err-not-found))
    )
    (map-set mediators
      {mediator-id: mediator-id}
      (merge mediator {
        certification-status: "suspended",
        active: false
      })
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-mediator (mediator-id uint))
  (map-get? mediators {mediator-id: mediator-id})
)

(define-read-only (get-mediator-info (mediator-principal principal))
  (get-mediator-by-principal mediator-principal)
)

(define-read-only (get-training-record (record-id uint))
  (map-get? training-records {record-id: record-id})
)

(define-read-only (get-specialization (specialization-id uint))
  (map-get? specializations {specialization-id: specialization-id})
)

(define-read-only (get-mediator-availability (mediator-id uint) (time-period uint))
  (map-get? mediator-availability {mediator-id: mediator-id, time-period: time-period})
)

(define-read-only (get-performance-review (review-id uint))
  (map-get? performance-reviews {review-id: review-id})
)

(define-read-only (is-mediator-certified (mediator-id uint))
  (match (map-get? mediators {mediator-id: mediator-id})
    mediator (and
      (get active mediator)
      (is-eq (get certification-status mediator) "certified")
      (match (get expiry-date mediator)
        expiry (> expiry u1000000)
        false
      )
    )
    false
  )
)

(define-read-only (get-contract-stats)
  {
    total-mediators: (- (var-get next-mediator-id) u1),
    total-training-records: (- (var-get next-training-record-id) u1),
    total-specializations: (- (var-get next-specialization-id) u1),
    minimum-training-hours: (var-get minimum-training-hours),
    annual-ce-hours: (var-get annual-ce-hours),
    certification-period: (var-get certification-period)
  }
)

(define-read-only (get-mediator-qualifications (mediator-id uint))
  (match (map-get? mediators {mediator-id: mediator-id})
    mediator
      (some {
        mediator-id: mediator-id,
        certification-status: (get certification-status mediator),
        total-training-hours: (get total-training-hours mediator),
        annual-ce-hours: (get annual-ce-hours mediator),
        cases-handled: (get cases-handled mediator),
        success-rate: (get success-rate mediator),
        community-rating: (get community-rating mediator),
        certification-valid: (is-mediator-certified mediator-id)
      })
    none
  )
)

;; title: mediator-training
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;


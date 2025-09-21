;; Neighborhood Mediation Service - Dispute Intake Contract
;; Intake and categorize neighborhood disputes for appropriate mediation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-status (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-mediator-unavailable (err u205))
(define-constant err-invalid-priority (err u206))
(define-constant err-case-closed (err u207))

;; Data Variables
(define-data-var next-case-id uint u1)
(define-data-var next-session-id uint u1)
(define-data-var next-note-id uint u1)
(define-data-var standard-session-duration uint u7200) ;; 2 hours in seconds
(define-data-var maximum-case-duration uint u2592000) ;; 30 days maximum

;; Data Maps
(define-map dispute-cases
  { case-id: uint }
  {
    complainant: principal,
    respondent: (optional principal),
    case-title: (string-ascii 100),
    dispute-type: (string-ascii 30), ;; "property", "noise", "pets", "parking", "communication", "maintenance"
    description: (string-ascii 500),
    location: (string-ascii 100),
    priority: (string-ascii 10), ;; "low", "medium", "high", "urgent"
    status: (string-ascii 20), ;; "submitted", "assigned", "in-progress", "resolved", "cancelled"
    submission-date: uint,
    assigned-mediator: (optional principal),
    assignment-date: (optional uint),
    estimated-sessions: uint,
    actual-sessions: uint,
    resolution-date: (optional uint),
    confidential: bool
  }
)

(define-map mediation-sessions
  { session-id: uint }
  {
    case-id: uint,
    session-number: uint,
    mediator: principal,
    scheduled-date: uint,
    scheduled-duration: uint,
    actual-start-time: (optional uint),
    actual-end-time: (optional uint),
    location: (string-ascii 100),
    session-type: (string-ascii 20), ;; "initial", "follow-up", "final", "emergency"
    attendees: (list 10 principal),
    session-notes: (optional (string-ascii 500)),
    outcomes: (optional (string-ascii 300)),
    next-steps: (optional (string-ascii 300)),
    status: (string-ascii 20) ;; "scheduled", "in-progress", "completed", "cancelled", "rescheduled"
  }
)

(define-map case-participants
  { case-id: uint, participant: principal }
  {
    role: (string-ascii 20), ;; "complainant", "respondent", "observer", "support"
    contact-info: (string-ascii 100),
    participation-status: (string-ascii 20), ;; "active", "withdrew", "non-responsive"
    communication-preferences: (string-ascii 50),
    availability-notes: (optional (string-ascii 200))
  }
)

(define-map case-notes
  { note-id: uint }
  {
    case-id: uint,
    author: principal,
    note-type: (string-ascii 20), ;; "intake", "progress", "resolution", "follow-up"
    timestamp: uint,
    content: (string-ascii 500),
    confidential: bool,
    action-required: bool,
    follow-up-date: (optional uint)
  }
)

(define-map dispute-categories
  { category: (string-ascii 30) }
  {
    description: (string-ascii 200),
    typical-duration: uint, ;; in hours
    complexity-level: uint, ;; 1-5 scale
    required-mediator-specialization: (optional (string-ascii 50)),
    success-rate: uint,
    active: bool
  }
)

(define-map mediator-assignments
  { mediator: principal, time-period: uint }
  {
    active-cases: (list 10 uint),
    case-capacity: uint,
    specializations: (list 5 (string-ascii 30)),
    availability-schedule: (string-ascii 200),
    last-assignment: (optional uint)
  }
)

(define-map case-timeline
  { case-id: uint, event-id: uint }
  {
    event-type: (string-ascii 30), ;; "submitted", "assigned", "session-scheduled", "session-completed", "resolved"
    timestamp: uint,
    description: (string-ascii 200),
    performed-by: principal,
    related-session: (optional uint)
  }
)

;; Data Variables for ID tracking
(define-data-var next-event-id uint u1)

;; Public Functions

;; Submit a dispute case
(define-public (submit-dispute (case-title (string-ascii 100)) (dispute-type (string-ascii 30)) (description (string-ascii 500)) (location (string-ascii 100)) (respondent (optional principal)) (priority (string-ascii 10)))
  (let
    (
      (case-id (var-get next-case-id))
      (current-time u1000000)
    )
    (asserts! (or (is-eq priority "low") 
                  (or (is-eq priority "medium") 
                      (or (is-eq priority "high") 
                          (is-eq priority "urgent")))) err-invalid-priority)
    (asserts! (or (is-eq dispute-type "property") 
                  (or (is-eq dispute-type "noise") 
                      (or (is-eq dispute-type "pets") 
                          (or (is-eq dispute-type "parking") 
                              (or (is-eq dispute-type "communication") 
                                  (is-eq dispute-type "maintenance")))))) err-invalid-status)
    
    ;; Create dispute case
    (map-set dispute-cases
      {case-id: case-id}
      {
        complainant: tx-sender,
        respondent: respondent,
        case-title: case-title,
        dispute-type: dispute-type,
        description: description,
        location: location,
        priority: priority,
        status: "submitted",
        submission-date: current-time,
        assigned-mediator: none,
        assignment-date: none,
        estimated-sessions: u1, ;; Default estimate
        actual-sessions: u0,
        resolution-date: none,
        confidential: true ;; Default to confidential
      }
    )
    
    ;; Register complainant as participant
    (map-set case-participants
      {case-id: case-id, participant: tx-sender}
      {
        role: "complainant",
        contact-info: "", ;; Would be populated separately
        participation-status: "active",
        communication-preferences: "email",
        availability-notes: none
      }
    )
    
    ;; Register respondent as participant if provided
    (match respondent
      resp-principal (map-set case-participants
        {case-id: case-id, participant: resp-principal}
        {
          role: "respondent",
          contact-info: "",
          participation-status: "active",
          communication-preferences: "email",
          availability-notes: none
        }
      )
      true
    )
    
    ;; Log case submission event
    (unwrap-panic (log-case-event case-id "submitted" "Case submitted by complainant" tx-sender none))
    
    ;; Increment case ID
    (var-set next-case-id (+ case-id u1))
    
    (ok case-id)
  )
)

;; Assign mediator to case
(define-public (assign-mediator (case-id uint) (mediator principal))
  (let
    (
      (case-data (unwrap! (map-get? dispute-cases {case-id: case-id}) err-not-found))
      (current-time u1000000)
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only) ;; Only admin can assign initially
    (asserts! (is-eq (get status case-data) "submitted") err-invalid-status)
    
    ;; Update case with assigned mediator
    (map-set dispute-cases
      {case-id: case-id}
      (merge case-data {
        assigned-mediator: (some mediator),
        assignment-date: (some current-time),
        status: "assigned"
      })
    )
    
    ;; Log assignment event
    (unwrap-panic (log-case-event case-id "assigned" "Mediator assigned to case" tx-sender none))
    
    (ok true)
  )
)

;; Schedule mediation session
(define-public (schedule-mediation-session (case-id uint) (scheduled-date uint) (duration uint) (location (string-ascii 100)) (session-type (string-ascii 20)))
  (let
    (
      (session-id (var-get next-session-id))
      (case-data (unwrap! (map-get? dispute-cases {case-id: case-id}) err-not-found))
      (session-number (+ (get actual-sessions case-data) u1))
    )
    (asserts! (is-some (get assigned-mediator case-data)) err-mediator-unavailable)
    (asserts! (is-eq tx-sender (unwrap-panic (get assigned-mediator case-data))) err-unauthorized)
    (asserts! (not (is-eq (get status case-data) "resolved")) err-case-closed)
    
    ;; Create mediation session
    (map-set mediation-sessions
      {session-id: session-id}
      {
        case-id: case-id,
        session-number: session-number,
        mediator: tx-sender,
        scheduled-date: scheduled-date,
        scheduled-duration: duration,
        actual-start-time: none,
        actual-end-time: none,
        location: location,
        session-type: session-type,
        attendees: (list),
        session-notes: none,
        outcomes: none,
        next-steps: none,
        status: "scheduled"
      }
    )
    
    ;; Update case status
    (map-set dispute-cases
      {case-id: case-id}
      (merge case-data {status: "in-progress"})
    )
    
    ;; Log session scheduled event
    (unwrap-panic (log-case-event case-id "session-scheduled" "Mediation session scheduled" tx-sender (some session-id)))
    
    ;; Increment session ID
    (var-set next-session-id (+ session-id u1))
    
    (ok session-id)
  )
)

;; Start mediation session
(define-public (start-mediation-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? mediation-sessions {session-id: session-id}) err-not-found))
      (current-time u1000000)
    )
    (asserts! (is-eq tx-sender (get mediator session)) err-unauthorized)
    (asserts! (is-eq (get status session) "scheduled") err-invalid-status)
    
    ;; Update session start
    (map-set mediation-sessions
      {session-id: session-id}
      (merge session {
        actual-start-time: (some current-time),
        status: "in-progress"
      })
    )
    
    (ok true)
  )
)

;; Complete mediation session
(define-public (complete-mediation-session (session-id uint) (session-notes (optional (string-ascii 500))) (outcomes (optional (string-ascii 300))) (next-steps (optional (string-ascii 300))))
  (let
    (
      (session (unwrap! (map-get? mediation-sessions {session-id: session-id}) err-not-found))
      (current-time u1000000)
      (case-id (get case-id session))
    )
    (asserts! (is-eq tx-sender (get mediator session)) err-unauthorized)
    (asserts! (is-eq (get status session) "in-progress") err-invalid-status)
    
    ;; Update session completion
    (map-set mediation-sessions
      {session-id: session-id}
      (merge session {
        actual-end-time: (some current-time),
        session-notes: session-notes,
        outcomes: outcomes,
        next-steps: next-steps,
        status: "completed"
      })
    )
    
    ;; Update case session count
    (let
      (
        (case-data (unwrap! (map-get? dispute-cases {case-id: case-id}) err-not-found))
      )
      (map-set dispute-cases
        {case-id: case-id}
        (merge case-data {
          actual-sessions: (+ (get actual-sessions case-data) u1)
        })
      )
    )
    
    ;; Log session completed event
    (unwrap-panic (log-case-event case-id "session-completed" "Mediation session completed" tx-sender (some session-id)))
    
    (ok true)
  )
)

;; Resolve case
(define-public (resolve-case (case-id uint) (resolution-notes (string-ascii 500)))
  (let
    (
      (case-data (unwrap! (map-get? dispute-cases {case-id: case-id}) err-not-found))
      (current-time u1000000)
    )
    (asserts! (is-eq tx-sender (unwrap! (get assigned-mediator case-data) err-unauthorized)) err-unauthorized)
    (asserts! (not (is-eq (get status case-data) "resolved")) err-case-closed)
    
    ;; Update case resolution
    (map-set dispute-cases
      {case-id: case-id}
      (merge case-data {
        status: "resolved",
        resolution-date: (some current-time)
      })
    )
    
    ;; Add resolution note
    (unwrap-panic (add-case-note case-id "resolution" resolution-notes false false none))
    
    ;; Log resolution event
    (unwrap-panic (log-case-event case-id "resolved" "Case resolved through mediation" tx-sender none))
    
    (ok true)
  )
)

;; Add case note
(define-public (add-case-note (case-id uint) (note-type (string-ascii 20)) (content (string-ascii 500)) (confidential bool) (action-required bool) (follow-up-date (optional uint)))
  (let
    (
      (note-id (var-get next-note-id))
      (current-time u1000000)
      (case-data (unwrap! (map-get? dispute-cases {case-id: case-id}) err-not-found))
    )
    ;; Check authorization - complainant, assigned mediator, or admin can add notes
    (asserts! (or (is-eq tx-sender (get complainant case-data))
                  (match (get assigned-mediator case-data)
                    mediator (is-eq tx-sender mediator)
                    false
                  )
                  (is-eq tx-sender contract-owner)) err-unauthorized)
    
    ;; Create case note
    (map-set case-notes
      {note-id: note-id}
      {
        case-id: case-id,
        author: tx-sender,
        note-type: note-type,
        timestamp: current-time,
        content: content,
        confidential: confidential,
        action-required: action-required,
        follow-up-date: follow-up-date
      }
    )
    
    ;; Increment note ID
    (var-set next-note-id (+ note-id u1))
    
    (ok note-id)
  )
)

;; Update case status
(define-public (update-case-status (case-id uint) (new-status (string-ascii 20)))
  (let
    (
      (case-data (unwrap! (map-get? dispute-cases {case-id: case-id}) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get complainant case-data))
                  (match (get assigned-mediator case-data)
                    mediator (is-eq tx-sender mediator)
                    false
                  )
                  (is-eq tx-sender contract-owner)) err-unauthorized)
    (asserts! (or (is-eq new-status "submitted") 
                  (or (is-eq new-status "assigned") 
                      (or (is-eq new-status "in-progress") 
                          (or (is-eq new-status "resolved") 
                              (is-eq new-status "cancelled"))))) err-invalid-status)
    
    ;; Update case status
    (map-set dispute-cases
      {case-id: case-id}
      (merge case-data {status: new-status})
    )
    
    (ok true)
  )
)

;; Private Helper Functions

(define-private (log-case-event (case-id uint) (event-type (string-ascii 30)) (description (string-ascii 200)) (performed-by principal) (related-session (optional uint)))
  (let
    (
      (event-id (var-get next-event-id))
      (current-time u1000000)
    )
    (map-set case-timeline
      {case-id: case-id, event-id: event-id}
      {
        event-type: event-type,
        timestamp: current-time,
        description: description,
        performed-by: performed-by,
        related-session: related-session
      }
    )
    (var-set next-event-id (+ event-id u1))
    (ok event-id)
  )
)

;; Read-only Functions

(define-read-only (get-dispute-case (case-id uint))
  (map-get? dispute-cases {case-id: case-id})
)

(define-read-only (get-mediation-session (session-id uint))
  (map-get? mediation-sessions {session-id: session-id})
)

(define-read-only (get-case-participant (case-id uint) (participant principal))
  (map-get? case-participants {case-id: case-id, participant: participant})
)

(define-read-only (get-case-note (note-id uint))
  (map-get? case-notes {note-id: note-id})
)

(define-read-only (get-dispute-category (category (string-ascii 30)))
  (map-get? dispute-categories {category: category})
)

(define-read-only (get-case-timeline-event (case-id uint) (event-id uint))
  (map-get? case-timeline {case-id: case-id, event-id: event-id})
)

(define-read-only (get-contract-stats)
  {
    total-cases: (- (var-get next-case-id) u1),
    total-sessions: (- (var-get next-session-id) u1),
    total-notes: (- (var-get next-note-id) u1),
    standard-session-duration: (var-get standard-session-duration),
    maximum-case-duration: (var-get maximum-case-duration)
  }
)

(define-read-only (get-case-summary (case-id uint))
  (match (map-get? dispute-cases {case-id: case-id})
    case-data
      (some {
        case-id: case-id,
        case-title: (get case-title case-data),
        dispute-type: (get dispute-type case-data),
        status: (get status case-data),
        priority: (get priority case-data),
        submission-date: (get submission-date case-data),
        assigned-mediator: (get assigned-mediator case-data),
        actual-sessions: (get actual-sessions case-data),
        resolution-date: (get resolution-date case-data),
        days-open: (if (is-some (get resolution-date case-data))
          (/ (- (unwrap-panic (get resolution-date case-data)) (get submission-date case-data)) u86400)
          (/ (- u1000000 (get submission-date case-data)) u86400)
        )
      })
    none
  )
)

(define-read-only (is-case-active (case-id uint))
  (match (map-get? dispute-cases {case-id: case-id})
    case-data (and
      (not (is-eq (get status case-data) "resolved"))
      (not (is-eq (get status case-data) "cancelled"))
    )
    false
  )
)

;; title: dispute-intake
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


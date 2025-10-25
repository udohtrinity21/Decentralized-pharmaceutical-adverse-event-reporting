;; Adverse Event Aggregator Smart Contract
;; Real-time pharmaceutical adverse event reporting, pattern analysis, and recall coordination

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))
(define-constant err-already-recalled (err u103))
(define-constant err-not-authorized-reporter (err u104))
(define-constant err-product-inactive (err u105))
(define-constant err-event-already-verified (err u106))

;; Severity levels
(define-constant severity-minor u1)
(define-constant severity-moderate u2)
(define-constant severity-serious u3)
(define-constant severity-life-threatening u4)
(define-constant severity-fatal u5)

;; Data Variables
(define-data-var product-counter uint u0)
(define-data-var event-counter uint u0)
(define-data-var alert-counter uint u0)
(define-data-var recall-counter uint u0)
(define-data-var total-events-reported uint u0)

;; Data Maps
(define-map products
    uint
    {
        manufacturer: principal,
        product-name: (string-ascii 100),
        batch-number: (string-ascii 50),
        alert-threshold: uint,
        events-count: uint,
        verified-events-count: uint,
        recall-status: bool,
        active: bool,
        registered-at: uint
    }
)

(define-map adverse-events
    uint
    {
        product-id: uint,
        reporter: (optional principal),
        severity: uint,
        event-description: (string-ascii 500),
        reported-at: uint,
        verified: bool,
        verified-at: (optional uint),
        verified-by: (optional principal)
    }
)

(define-map safety-alerts
    uint
    {
        product-id: uint,
        alert-type: (string-ascii 50),
        events-triggering: uint,
        severity-level: uint,
        issued-at: uint,
        alert-message: (string-ascii 300),
        acknowledged: bool
    }
)

(define-map product-recalls
    uint
    {
        product-id: uint,
        initiator: principal,
        recall-reason: (string-ascii 300),
        initiated-at: uint,
        affected-events: uint,
        recall-scope: (string-ascii 100)
    }
)

(define-map authorized-reporters
    principal
    {
        authorized: bool,
        organization: (string-ascii 100),
        authorized-at: uint
    }
)

(define-map manufacturer-products
    principal
    (list 100 uint)
)

(define-map product-events
    uint
    (list 100 uint)
)

;; Private Functions
(define-private (is-manufacturer (product-id uint) (caller principal))
    (match (map-get? products product-id)
        product (is-eq (get manufacturer product) caller)
        false
    )
)

(define-private (calculate-severity-score (event-count uint) (threshold uint))
    (if (>= event-count (* threshold u3))
        u5
        (if (>= event-count (* threshold u2))
            u4
            (if (>= event-count threshold)
                u3
                u2
            )
        )
    )
)

;; Public Functions

;; Register a pharmaceutical product
(define-public (register-product (product-name (string-ascii 100)) (batch-number (string-ascii 50)) (alert-threshold uint))
    (let
        (
            (product-id (+ (var-get product-counter) u1))
        )
        (asserts! (> alert-threshold u0) err-invalid-input)
        (map-set products product-id
            {
                manufacturer: tx-sender,
                product-name: product-name,
                batch-number: batch-number,
                alert-threshold: alert-threshold,
                events-count: u0,
                verified-events-count: u0,
                recall-status: false,
                active: true,
                registered-at: stacks-block-height
            }
        )
        (var-set product-counter product-id)
        (map-set manufacturer-products tx-sender
            (unwrap! (as-max-len? (append (default-to (list) (map-get? manufacturer-products tx-sender)) product-id) u100) err-invalid-input)
        )
        (ok product-id)
    )
)

;; Report adverse event
(define-public (report-adverse-event (product-id uint) (severity uint) (event-description (string-ascii 500)) (anonymous bool))
    (let
        (
            (product (unwrap! (map-get? products product-id) err-not-found))
            (event-id (+ (var-get event-counter) u1))
            (reporter-info (if anonymous none (some tx-sender)))
        )
        (asserts! (get active product) err-product-inactive)
        (asserts! (and (>= severity severity-minor) (<= severity severity-fatal)) err-invalid-input)
        
        (map-set adverse-events event-id
            {
                product-id: product-id,
                reporter: reporter-info,
                severity: severity,
                event-description: event-description,
                reported-at: stacks-block-height,
                verified: false,
                verified-at: none,
                verified-by: none
            }
        )
        
        (map-set products product-id
            (merge product {
                events-count: (+ (get events-count product) u1)
            })
        )
        
        (map-set product-events product-id
            (unwrap! (as-max-len? (append (default-to (list) (map-get? product-events product-id)) event-id) u100) err-invalid-input)
        )
        
        (var-set event-counter event-id)
        (var-set total-events-reported (+ (var-get total-events-reported) u1))
        
        (try! (check-alert-threshold product-id))
        
        (ok event-id)
    )
)

;; Check if alert threshold is reached and trigger alert
(define-private (check-alert-threshold (product-id uint))
    (let
        (
            (product (unwrap! (map-get? products product-id) err-not-found))
        )
        (if (>= (get events-count product) (get alert-threshold product))
            (trigger-safety-alert product-id)
            (ok false)
        )
    )
)

;; Trigger safety alert
(define-private (trigger-safety-alert (product-id uint))
    (let
        (
            (product (unwrap! (map-get? products product-id) err-not-found))
            (alert-id (+ (var-get alert-counter) u1))
            (severity-level (calculate-severity-score (get events-count product) (get alert-threshold product)))
        )
        (map-set safety-alerts alert-id
            {
                product-id: product-id,
                alert-type: "threshold-exceeded",
                events-triggering: (get events-count product),
                severity-level: severity-level,
                issued-at: stacks-block-height,
                alert-message: "Adverse event threshold exceeded - immediate investigation required",
                acknowledged: false
            }
        )
        (var-set alert-counter alert-id)
        (ok true)
    )
)

;; Verify adverse event
(define-public (verify-event (event-id uint))
    (let
        (
            (event (unwrap! (map-get? adverse-events event-id) err-not-found))
            (product (unwrap! (map-get? products (get product-id event)) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (not (get verified event)) err-event-already-verified)
        
        (map-set adverse-events event-id
            (merge event {
                verified: true,
                verified-at: (some stacks-block-height),
                verified-by: (some tx-sender)
            })
        )
        
        (map-set products (get product-id event)
            (merge product {
                verified-events-count: (+ (get verified-events-count product) u1)
            })
        )
        
        (ok true)
    )
)

;; Initiate product recall
(define-public (initiate-recall (product-id uint) (recall-reason (string-ascii 300)) (recall-scope (string-ascii 100)))
    (let
        (
            (product (unwrap! (map-get? products product-id) err-not-found))
            (recall-id (+ (var-get recall-counter) u1))
        )
        (asserts! (is-manufacturer product-id tx-sender) err-unauthorized)
        (asserts! (not (get recall-status product)) err-already-recalled)
        
        (map-set product-recalls recall-id
            {
                product-id: product-id,
                initiator: tx-sender,
                recall-reason: recall-reason,
                initiated-at: stacks-block-height,
                affected-events: (get events-count product),
                recall-scope: recall-scope
            }
        )
        
        (map-set products product-id
            (merge product {
                recall-status: true,
                active: false
            })
        )
        
        (var-set recall-counter recall-id)
        
        ;; Create critical alert for recall
        (let ((alert-id (+ (var-get alert-counter) u1)))
            (map-set safety-alerts alert-id
                {
                    product-id: product-id,
                    alert-type: "product-recall",
                    events-triggering: (get events-count product),
                    severity-level: u5,
                    issued-at: stacks-block-height,
                    alert-message: recall-reason,
                    acknowledged: false
                }
            )
            (var-set alert-counter alert-id)
        )
        
        (ok recall-id)
    )
)

;; Authorize healthcare reporter
(define-public (authorize-reporter (reporter principal) (organization (string-ascii 100)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (map-set authorized-reporters reporter
            {
                authorized: true,
                organization: organization,
                authorized-at: stacks-block-height
            }
        )
        (ok true)
    )
)

;; Revoke reporter authorization
(define-public (revoke-reporter (reporter principal))
    (let
        (
            (reporter-info (unwrap! (map-get? authorized-reporters reporter) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (map-set authorized-reporters reporter
            (merge reporter-info {authorized: false})
        )
        (ok true)
    )
)

;; Acknowledge safety alert
(define-public (acknowledge-alert (alert-id uint))
    (let
        (
            (alert (unwrap! (map-get? safety-alerts alert-id) err-not-found))
        )
        (asserts! (is-manufacturer (get product-id alert) tx-sender) err-unauthorized)
        (map-set safety-alerts alert-id
            (merge alert {acknowledged: true})
        )
        (ok true)
    )
)

;; Update product alert threshold
(define-public (update-alert-threshold (product-id uint) (new-threshold uint))
    (let
        (
            (product (unwrap! (map-get? products product-id) err-not-found))
        )
        (asserts! (is-manufacturer product-id tx-sender) err-unauthorized)
        (asserts! (> new-threshold u0) err-invalid-input)
        (map-set products product-id
            (merge product {alert-threshold: new-threshold})
        )
        (ok true)
    )
)

;; Deactivate product
(define-public (deactivate-product (product-id uint))
    (let
        (
            (product (unwrap! (map-get? products product-id) err-not-found))
        )
        (asserts! (is-manufacturer product-id tx-sender) err-unauthorized)
        (map-set products product-id
            (merge product {active: false})
        )
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-product (product-id uint))
    (ok (map-get? products product-id))
)

(define-read-only (get-adverse-event (event-id uint))
    (ok (map-get? adverse-events event-id))
)

(define-read-only (get-safety-alert (alert-id uint))
    (ok (map-get? safety-alerts alert-id))
)

(define-read-only (get-recall (recall-id uint))
    (ok (map-get? product-recalls recall-id))
)

(define-read-only (is-reporter-authorized (reporter principal))
    (match (map-get? authorized-reporters reporter)
        reporter-info (ok (get authorized reporter-info))
        (ok false)
    )
)

(define-read-only (get-manufacturer-products (manufacturer principal))
    (ok (map-get? manufacturer-products manufacturer))
)

(define-read-only (get-product-events (product-id uint))
    (ok (map-get? product-events product-id))
)

(define-read-only (get-total-products)
    (ok (var-get product-counter))
)

(define-read-only (get-total-events)
    (ok (var-get event-counter))
)

(define-read-only (get-total-alerts)
    (ok (var-get alert-counter))
)

(define-read-only (get-total-recalls)
    (ok (var-get recall-counter))
)

(define-read-only (get-product-safety-status (product-id uint))
    (match (map-get? products product-id)
        product
            (ok {
                events-count: (get events-count product),
                verified-count: (get verified-events-count product),
                alert-threshold: (get alert-threshold product),
                recall-status: (get recall-status product),
                active: (get active product)
            })
        err-not-found
    )
)


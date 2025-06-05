
;; title: Reputation-Based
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


(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_FUNDS (err u101))
(define-constant ERR_LOAN_NOT_FOUND (err u102))
(define-constant ERR_LOAN_ALREADY_REPAID (err u103))
(define-constant ERR_INVALID_AMOUNT (err u104))
(define-constant ERR_LOAN_OVERDUE (err u105))
(define-constant ERR_INSUFFICIENT_REPUTATION (err u106))

(define-data-var next-loan-id uint u1)
(define-data-var total-pool-balance uint u0)

(define-map user-reputation principal {
    score: uint,
    total-borrowed: uint,
    total-repaid: uint,
    loans-count: uint,
    governance-participation: uint
})

(define-map loans uint {
    borrower: principal,
    lender: principal,
    amount: uint,
    interest-rate: uint,
    due-block: uint,
    repaid: bool,
    created-block: uint
})

(define-map lender-pool principal uint)

(define-public (deposit-to-pool (amount uint))
    (begin
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set total-pool-balance (+ (var-get total-pool-balance) amount))
        (map-set lender-pool tx-sender 
            (+ (default-to u0 (map-get? lender-pool tx-sender)) amount))
        (ok true)
    )
)

(define-public (withdraw-from-pool (amount uint))
    (let ((user-balance (default-to u0 (map-get? lender-pool tx-sender))))
        (asserts! (>= user-balance amount) ERR_INSUFFICIENT_FUNDS)
        (asserts! (>= (var-get total-pool-balance) amount) ERR_INSUFFICIENT_FUNDS)
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        (var-set total-pool-balance (- (var-get total-pool-balance) amount))
        (map-set lender-pool tx-sender (- user-balance amount))
        (ok true)
    )
)

(define-public (request-loan (amount uint) (duration-blocks uint))
    (let (
        (loan-id (var-get next-loan-id))
        (borrower-rep (get-user-reputation tx-sender))
        (interest-rate (calculate-interest-rate (get score borrower-rep)))
        (due-block (+ stacks-block-height duration-blocks))
    )
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (>= (get score borrower-rep) u50) ERR_INSUFFICIENT_REPUTATION)
        (asserts! (>= (var-get total-pool-balance) amount) ERR_INSUFFICIENT_FUNDS)
        
        (map-set loans loan-id {
            borrower: tx-sender,
            lender: CONTRACT_OWNER,
            amount: amount,
            interest-rate: interest-rate,
            due-block: due-block,
            repaid: false,
            created-block: stacks-block-height
        })
        
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        (var-set total-pool-balance (- (var-get total-pool-balance) amount))
        (var-set next-loan-id (+ loan-id u1))
        
        (update-user-reputation tx-sender amount u0 u1 u0)
        (ok loan-id)
    )
)

(define-public (repay-loan (loan-id uint))
    (let ((loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND)))
        (asserts! (is-eq (get borrower loan) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        
        (let (
            (principal-amount (get amount loan))
            (interest-amount (/ (* principal-amount (get interest-rate loan)) u10000))
            (total-repayment (+ principal-amount interest-amount))
        )
            (try! (stx-transfer? total-repayment tx-sender (as-contract tx-sender)))
            (var-set total-pool-balance (+ (var-get total-pool-balance) total-repayment))
            
            (map-set loans loan-id (merge loan { repaid: true }))
            
            (update-user-reputation tx-sender u0 total-repayment u0 u0)
            (increase-reputation-score tx-sender)
            (ok true)
        )
    )
)

(define-public (participate-in-governance)
    (begin
        (update-user-reputation tx-sender u0 u0 u0 u1)
        (increase-reputation-score tx-sender)
        (ok true)
    )
)

(define-public (liquidate-loan (loan-id uint))
    (let ((loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND)))
        (asserts! (> stacks-block-height (get due-block loan)) ERR_LOAN_OVERDUE)
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        
        (map-set loans loan-id (merge loan { repaid: true }))
        (decrease-reputation-score (get borrower loan))
        (ok true)
    )
)

(define-private (calculate-interest-rate (reputation-score uint))
    (if (>= reputation-score u90)
        u500
        (if (>= reputation-score u70)
            u750
            (if (>= reputation-score u50)
                u1000
                u1500
            )
        )
    )
)

(define-private (get-user-reputation (user principal))
    (default-to 
        { score: u100, total-borrowed: u0, total-repaid: u0, loans-count: u0, governance-participation: u0 }
        (map-get? user-reputation user)
    )
)

(define-private (update-user-reputation (user principal) (borrowed uint) (repaid uint) (loan-count uint) (governance uint))
    (let ((current-rep (get-user-reputation user)))
        (map-set user-reputation user {
            score: (get score current-rep),
            total-borrowed: (+ (get total-borrowed current-rep) borrowed),
            total-repaid: (+ (get total-repaid current-rep) repaid),
            loans-count: (+ (get loans-count current-rep) loan-count),
            governance-participation: (+ (get governance-participation current-rep) governance)
        })
    )
)

(define-private (increase-reputation-score (user principal))
    (let ((current-rep (get-user-reputation user)))
        (map-set user-reputation user 
            (merge current-rep { score: (if (>= (+ (get score current-rep) u5) u100) u100 (+ (get score current-rep) u5)) })
        )
    )
)

(define-private (decrease-reputation-score (user principal))
    (let ((current-rep (get-user-reputation user)))
        (map-set user-reputation user 
            (merge current-rep { score: (if (>= (get score current-rep) u20) (- (get score current-rep) u20) u0) })
        )
    )
)

(define-read-only (get-loan-details (loan-id uint))
    (map-get? loans loan-id)
)

(define-read-only (get-user-reputation-details (user principal))
    (get-user-reputation user)
)

(define-read-only (get-pool-balance)
    (var-get total-pool-balance)
)

(define-read-only (get-user-pool-balance (user principal))
    (default-to u0 (map-get? lender-pool user))
)

(define-read-only (calculate-loan-interest (loan-id uint))
    (match (map-get? loans loan-id)
        loan (let (
            (principal-amount (get amount loan))
            (interest-rate (get interest-rate loan))
        )
            (some (/ (* principal-amount interest-rate) u10000))
        )
        none
    )
)

(define-read-only (get-total-repayment (loan-id uint))
    (match (map-get? loans loan-id)
        loan (let (
            (principal-amount (get amount loan))
            (interest-amount (/ (* principal-amount (get interest-rate loan)) u10000))
        )
            (some (+ principal-amount interest-amount))
        )
        none
    )
)

(define-read-only (is-loan-overdue (loan-id uint))
    (match (map-get? loans loan-id)
        loan (some (and (> stacks-block-height (get due-block loan)) (not (get repaid loan))))
        none
    )
)

(define-read-only (get-user-interest-rate (user principal))
    (let ((rep-score (get score (get-user-reputation user))))
        (calculate-interest-rate rep-score)
    )
)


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

(define-constant ERR_ALREADY_REFERRED (err u107))
(define-constant ERR_SELF_REFERRAL (err u108))
(define-constant ERR_REFERRER_NOT_FOUND (err u109))
(define-constant REFERRAL_BONUS_REFERRER u10)
(define-constant REFERRAL_BONUS_REFEREE u5)

(define-constant ERR_POLICY_NOT_FOUND (err u202))
(define-constant ERR_POLICY_EXPIRED (err u203))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u205))

(define-constant MAX_EXTENSIONS_PER_LOAN u3)
(define-constant BASE_EXTENSION_FEE_RATE u200)
(define-constant ERR_MAX_EXTENSIONS_REACHED (err u150))
(define-constant ERR_LOAN_NOT_EXTENDABLE (err u151))

(define-constant ERR_INVALID_COLLATERAL (err u110))
(define-constant ERR_INSUFFICIENT_COLLATERAL (err u111))
(define-constant ERR_COLLATERAL_LOAN_NOT_FOUND (err u112))
(define-constant COLLATERAL_RATIO u125)
(define-constant LIQUIDATION_THRESHOLD u110)
(define-constant LIQUIDATION_PENALTY u5)

(define-data-var extension-fee-multiplier uint u100)

(define-data-var next-policy-id uint u1)
(define-data-var total-premiums uint u0)
(define-data-var total-claims-paid uint u0)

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


;; Referral System Data Maps
(define-map user-referrer principal principal)
(define-map referrer-stats principal {
    total-referrals: uint,
    successful-referrals: uint,
    total-bonus-earned: uint
})

;; Register a new user with referral code
(define-public (register-with-referral (referrer principal))
    (begin
        (asserts! (not (is-eq tx-sender referrer)) ERR_SELF_REFERRAL)
        (asserts! (is-none (map-get? user-referrer tx-sender)) ERR_ALREADY_REFERRED)
        (asserts! (is-some (map-get? user-reputation referrer)) ERR_REFERRER_NOT_FOUND)
        
        (map-set user-referrer tx-sender referrer)
        (update-referrer-stats referrer u1 u0 u0)
        (increase-reputation-score tx-sender)
        (ok true)
    )
)

;; Modified repay-loan function to include referral bonuses
(define-public (repay-loan-with-referral (loan-id uint))
    (let ((loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND)))
        (asserts! (is-eq (get borrower loan) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        
        (let (
            (principal-amount (get amount loan))
            (interest-amount (/ (* principal-amount (get interest-rate loan)) u10000))
            (total-repayment (+ principal-amount interest-amount))
            (referrer (map-get? user-referrer tx-sender))
        )
            (try! (stx-transfer? total-repayment tx-sender (as-contract tx-sender)))
            (var-set total-pool-balance (+ (var-get total-pool-balance) total-repayment))
            (map-set loans loan-id (merge loan { repaid: true }))
            
            (update-user-reputation tx-sender u0 total-repayment u0 u0)
            (increase-reputation-score tx-sender)
            
            (match referrer
                ref-principal (begin
                    (update-referrer-stats ref-principal u0 u1 REFERRAL_BONUS_REFERRER)
                    (boost-reputation-score ref-principal REFERRAL_BONUS_REFERRER)
                    (boost-reputation-score tx-sender REFERRAL_BONUS_REFEREE)
                )
                true
            )
            (ok true)
        )
    )
)

;; Private function to update referrer statistics
(define-private (update-referrer-stats (referrer principal) (new-referrals uint) (successful-referrals uint) (bonus-earned uint))
    (let ((current-stats (default-to 
        { total-referrals: u0, successful-referrals: u0, total-bonus-earned: u0 }
        (map-get? referrer-stats referrer))))
        (map-set referrer-stats referrer {
            total-referrals: (+ (get total-referrals current-stats) new-referrals),
            successful-referrals: (+ (get successful-referrals current-stats) successful-referrals),
            total-bonus-earned: (+ (get total-bonus-earned current-stats) bonus-earned)
        })
    )
)

;; Private function to boost reputation score by specific amount
(define-private (boost-reputation-score (user principal) (bonus uint))
    (let ((current-rep (get-user-reputation user)))
        (map-set user-reputation user 
            (merge current-rep { 
                score: (if (>= (+ (get score current-rep) bonus) u100) 
                    u100 
                    (+ (get score current-rep) bonus)
                )
            })
        )
    )
)

;; Read-only function to get referrer of a user
(define-read-only (get-user-referrer (user principal))
    (map-get? user-referrer user)
)

;; Read-only function to get referrer statistics
(define-read-only (get-referrer-stats (referrer principal))
    (default-to 
        { total-referrals: u0, successful-referrals: u0, total-bonus-earned: u0 }
        (map-get? referrer-stats referrer)
    )
)

;; Read-only function to check if user was referred
(define-read-only (is-referred-user (user principal))
    (is-some (map-get? user-referrer user))
)


(define-map insurance-policies uint {
    borrower: principal,
    insurer: principal,
    loan-id: uint,
    premium-paid: uint,
    coverage-amount: uint,
    expiry-block: uint,
    active: bool,
    claimed: bool
})

(define-map insurer-pool principal uint)
(define-map insurer-stats principal {
    policies-written: uint,
    total-premiums-earned: uint,
    claims-paid: uint
})

(define-public (become-insurer (stake-amount uint))
    (begin
        (asserts! (> stake-amount u0) ERR_INVALID_AMOUNT)
        (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
        (map-set insurer-pool tx-sender 
            (+ (default-to u0 (map-get? insurer-pool tx-sender)) stake-amount))
        (ok true)
    )
)

(define-public (purchase-insurance (loan-id uint) (coverage-blocks uint))
    (let (
        (policy-id (var-get next-policy-id))
        (premium (calculate-premium coverage-blocks))
        (available-insurers (get-available-insurers))
        (selected-insurer (unwrap! available-insurers ERR_INSUFFICIENT_FUNDS))
    )
        (asserts! (> coverage-blocks u0) ERR_INVALID_AMOUNT)
        (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
        
        (map-set insurance-policies policy-id {
            borrower: tx-sender,
            insurer: selected-insurer,
            loan-id: loan-id,
            premium-paid: premium,
            coverage-amount: u20,
            expiry-block: (+ stacks-block-height coverage-blocks),
            active: true,
            claimed: false
        })
        
        (var-set next-policy-id (+ policy-id u1))
        (var-set total-premiums (+ (var-get total-premiums) premium))
        (update-insurer-stats selected-insurer premium u0)
        (ok policy-id)
    )
)

(define-public (file-claim (policy-id uint))
    (let ((policy (unwrap! (map-get? insurance-policies policy-id) ERR_POLICY_NOT_FOUND)))
        (asserts! (is-eq (get borrower policy) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (get active policy) ERR_POLICY_EXPIRED)
        (asserts! (not (get claimed policy)) ERR_CLAIM_ALREADY_PROCESSED)
        (asserts! (< stacks-block-height (get expiry-block policy)) ERR_POLICY_EXPIRED)
        
        (map-set insurance-policies policy-id (merge policy { claimed: true, active: false }))
        (var-set total-claims-paid (+ (var-get total-claims-paid) (get coverage-amount policy)))
        (update-insurer-stats (get insurer policy) u0 (get coverage-amount policy))
        (ok (get coverage-amount policy))
    )
)

(define-private (calculate-premium (coverage-blocks uint))
    (/ (* coverage-blocks u50) u1000)
)

(define-private (get-available-insurers)
    (ok 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)
)

(define-private (update-insurer-stats (insurer principal) (premium-earned uint) (claim-paid uint))
    (let ((current-stats (default-to 
        { policies-written: u0, total-premiums-earned: u0, claims-paid: u0 }
        (map-get? insurer-stats insurer))))
        (map-set insurer-stats insurer {
            policies-written: (+ (get policies-written current-stats) u1),
            total-premiums-earned: (+ (get total-premiums-earned current-stats) premium-earned),
            claims-paid: (+ (get claims-paid current-stats) claim-paid)
        })
    )
)

(define-read-only (get-policy-details (policy-id uint))
    (map-get? insurance-policies policy-id)
)

(define-read-only (get-insurer-balance (insurer principal))
    (default-to u0 (map-get? insurer-pool insurer))
)

(define-read-only (get-total-premiums)
    (var-get total-premiums)
)


(define-map loan-extensions uint {
    extensions-count: uint,
    total-extension-fees: uint,
    last-extension-block: uint
})

(define-map daily-extension-revenue uint uint)

(define-public (extend-loan (loan-id uint) (extension-blocks uint))
    (let (
        (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
        (borrower-rep (get-user-reputation (get borrower loan)))
        (extension-data (default-to 
            { extensions-count: u0, total-extension-fees: u0, last-extension-block: u0 }
            (map-get? loan-extensions loan-id)))
    )
        (asserts! (is-eq (get borrower loan) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        (asserts! (< (get extensions-count extension-data) MAX_EXTENSIONS_PER_LOAN) ERR_MAX_EXTENSIONS_REACHED)
        (asserts! (> extension-blocks u0) ERR_INVALID_AMOUNT)
        (asserts! (<= extension-blocks u2000) ERR_INVALID_AMOUNT)
        
        (let (
            (extension-fee (calculate-extension-fee (get amount loan) (get score borrower-rep) extension-blocks))
            (new-due-block (+ (get due-block loan) extension-blocks))
        )
            (try! (stx-transfer? extension-fee tx-sender (as-contract tx-sender)))
            
            (map-set loans loan-id (merge loan { due-block: new-due-block }))
            (map-set loan-extensions loan-id {
                extensions-count: (+ (get extensions-count extension-data) u1),
                total-extension-fees: (+ (get total-extension-fees extension-data) extension-fee),
                last-extension-block: stacks-block-height
            })
            
            (update-daily-revenue extension-fee)
            (ok { new-due-block: new-due-block, fee-paid: extension-fee })
        )
    )
)

(define-public (set-extension-fee-multiplier (new-multiplier uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= new-multiplier u300) ERR_INVALID_AMOUNT)
        (asserts! (>= new-multiplier u50) ERR_INVALID_AMOUNT)
        (var-set extension-fee-multiplier new-multiplier)
        (ok true)
    )
)

(define-private (calculate-extension-fee (loan-amount uint) (reputation-score uint) (blocks uint))
    (let (
        (base-fee (/ (* loan-amount BASE_EXTENSION_FEE_RATE blocks) u1000000))
        (reputation-discount (if (>= reputation-score u80) u80 (if (>= reputation-score u60) u90 u100)))
        (multiplier (var-get extension-fee-multiplier))
    )
        (/ (* base-fee reputation-discount multiplier) u10000)
    )
)

(define-private (update-daily-revenue (fee-amount uint))
    (let ((today (/ stacks-block-height u144)))
        (map-set daily-extension-revenue today
            (+ (default-to u0 (map-get? daily-extension-revenue today)) fee-amount))
    )
)

(define-read-only (get-loan-extension-info (loan-id uint))
    (map-get? loan-extensions loan-id)
)

(define-read-only (calculate-extension-cost (loan-id uint) (extension-blocks uint))
    (match (map-get? loans loan-id)
        loan (let (
            (borrower-rep (get-user-reputation (get borrower loan)))
        )
            (some (calculate-extension-fee (get amount loan) (get score borrower-rep) extension-blocks))
        )
        none
    )
)

(define-read-only (can-extend-loan (loan-id uint))
    (match (map-get? loans loan-id)
        loan (let (
            (extension-data (default-to 
                { extensions-count: u0, total-extension-fees: u0, last-extension-block: u0 }
                (map-get? loan-extensions loan-id)))
        )
            (some (and 
                (not (get repaid loan))
                (< (get extensions-count extension-data) MAX_EXTENSIONS_PER_LOAN)
            ))
        )
        none
    )
)

(define-read-only (get-daily-extension-revenue (day uint))
    (default-to u0 (map-get? daily-extension-revenue day))
)

(define-read-only (get-extension-fee-multiplier)
    (var-get extension-fee-multiplier)
)


(define-data-var next-collateral-loan-id uint u1)

(define-map collateral-loans uint {
    borrower: principal,
    collateral-amount: uint,
    loan-amount: uint,
    interest-rate: uint,
    due-block: uint,
    repaid: bool,
    liquidated: bool,
    created-block: uint
})

(define-public (request-collateral-loan (collateral-amount uint) (loan-amount uint) (duration-blocks uint))
    (let (
        (loan-id (var-get next-collateral-loan-id))
        (required-collateral (/ (* loan-amount COLLATERAL_RATIO) u100))
        (due-block (+ stacks-block-height duration-blocks))
        (interest-rate u800)
    )
        (asserts! (> collateral-amount u0) ERR_INVALID_COLLATERAL)
        (asserts! (> loan-amount u0) ERR_INVALID_AMOUNT)
        (asserts! (>= collateral-amount required-collateral) ERR_INSUFFICIENT_COLLATERAL)
        (asserts! (>= (var-get total-pool-balance) loan-amount) ERR_INSUFFICIENT_FUNDS)
        
        (try! (stx-transfer? collateral-amount tx-sender (as-contract tx-sender)))
        (try! (as-contract (stx-transfer? loan-amount tx-sender tx-sender)))
        
        (map-set collateral-loans loan-id {
            borrower: tx-sender,
            collateral-amount: collateral-amount,
            loan-amount: loan-amount,
            interest-rate: interest-rate,
            due-block: due-block,
            repaid: false,
            liquidated: false,
            created-block: stacks-block-height
        })
        
        (var-set total-pool-balance (- (var-get total-pool-balance) loan-amount))
        (var-set next-collateral-loan-id (+ loan-id u1))
        (ok loan-id)
    )
)

(define-public (repay-collateral-loan (loan-id uint))
    (let ((loan (unwrap! (map-get? collateral-loans loan-id) ERR_COLLATERAL_LOAN_NOT_FOUND)))
        (asserts! (is-eq (get borrower loan) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        (asserts! (not (get liquidated loan)) ERR_LOAN_ALREADY_REPAID)
        
        (let (
            (interest-amount (/ (* (get loan-amount loan) (get interest-rate loan)) u10000))
            (total-repayment (+ (get loan-amount loan) interest-amount))
        )
            (try! (stx-transfer? total-repayment tx-sender (as-contract tx-sender)))
            (try! (as-contract (stx-transfer? (get collateral-amount loan) tx-sender tx-sender)))
            
            (var-set total-pool-balance (+ (var-get total-pool-balance) total-repayment))
            (map-set collateral-loans loan-id (merge loan { repaid: true }))
            (ok true)
        )
    )
)

(define-public (liquidate-collateral-loan (loan-id uint))
    (let ((loan (unwrap! (map-get? collateral-loans loan-id) ERR_COLLATERAL_LOAN_NOT_FOUND)))
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        (asserts! (not (get liquidated loan)) ERR_LOAN_ALREADY_REPAID)
        (asserts! (> stacks-block-height (get due-block loan)) ERR_LOAN_OVERDUE)
        
        (let (
            (penalty-amount (/ (* (get collateral-amount loan) LIQUIDATION_PENALTY) u100))
            (remaining-collateral (- (get collateral-amount loan) penalty-amount))
        )
            (var-set total-pool-balance (+ (var-get total-pool-balance) remaining-collateral))
            (map-set collateral-loans loan-id (merge loan { liquidated: true }))
            (ok penalty-amount)
        )
    )
)

(define-read-only (get-collateral-loan-details (loan-id uint))
    (map-get? collateral-loans loan-id)
)

(define-read-only (calculate-collateral-ltv (loan-id uint))
    (match (map-get? collateral-loans loan-id)
        loan (some (/ (* (get loan-amount loan) u100) (get collateral-amount loan)))
        none
    )
)

(define-read-only (is-collateral-loan-liquidatable (loan-id uint))
    (match (map-get? collateral-loans loan-id)
        loan (some (and 
            (> stacks-block-height (get due-block loan))
            (not (get repaid loan))
            (not (get liquidated loan))
        ))
        none
    )
)


(define-map loan-performance uint {
    milestone-25-paid: bool,
    milestone-50-paid: bool,
    milestone-75-paid: bool,
    early-payment-count: uint,
    late-payment-count: uint,
    partial-payment-total: uint,
    performance-score: uint
})

(define-map borrower-performance-stats principal {
    total-early-payments: uint,
    total-on-time-payments: uint,
    total-late-payments: uint,
    average-performance-score: uint,
    streak-count: uint
})

(define-public (record-partial-payment (loan-id uint) (amount uint))
    (let (
        (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
        (perf (default-to 
            { milestone-25-paid: false, milestone-50-paid: false, milestone-75-paid: false, 
              early-payment-count: u0, late-payment-count: u0, partial-payment-total: u0, performance-score: u100 }
            (map-get? loan-performance loan-id)))
        (current-block stacks-block-height)
        (created-block (get created-block loan))
        (due-block (get due-block loan))
        (duration (- due-block created-block))
        (elapsed (- current-block created-block))
    )
        (asserts! (is-eq (get borrower loan) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (get repaid loan)) ERR_LOAN_ALREADY_REPAID)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set total-pool-balance (+ (var-get total-pool-balance) amount))
        
        (let (
            (is-early (< elapsed (/ (* duration u75) u100)))
            (milestone-25 (>= elapsed (/ (* duration u25) u100)))
            (milestone-50 (>= elapsed (/ (* duration u50) u100)))
            (milestone-75 (>= elapsed (/ (* duration u75) u100)))
        )
            (map-set loan-performance loan-id {
                milestone-25-paid: (or (get milestone-25-paid perf) milestone-25),
                milestone-50-paid: (or (get milestone-50-paid perf) milestone-50),
                milestone-75-paid: (or (get milestone-75-paid perf) milestone-75),
                early-payment-count: (if is-early (+ (get early-payment-count perf) u1) (get early-payment-count perf)),
                late-payment-count: (get late-payment-count perf),
                partial-payment-total: (+ (get partial-payment-total perf) amount),
                performance-score: (calculate-performance-score-update is-early)
            })
            
            (if is-early (update-borrower-performance tx-sender u1 u0 u0) true)
            (if is-early (boost-reputation-score tx-sender u2) true)
            (ok true)
        )
    )
)

(define-private (calculate-performance-score-update (is-early bool))
    (if is-early u105 u95)
)

(define-private (update-borrower-performance (user principal) (early uint) (on-time uint) (late uint))
    (let ((stats (default-to 
        { total-early-payments: u0, total-on-time-payments: u0, total-late-payments: u0, 
          average-performance-score: u100, streak-count: u0 }
        (map-get? borrower-performance-stats user))))
        (map-set borrower-performance-stats user {
            total-early-payments: (+ (get total-early-payments stats) early),
            total-on-time-payments: (+ (get total-on-time-payments stats) on-time),
            total-late-payments: (+ (get total-late-payments stats) late),
            average-performance-score: (get average-performance-score stats),
            streak-count: (if (> early u0) (+ (get streak-count stats) u1) u0)
        })
    )
)

(define-read-only (get-loan-performance (loan-id uint))
    (map-get? loan-performance loan-id)
)

(define-read-only (get-borrower-performance-stats (borrower principal))
    (default-to 
        { total-early-payments: u0, total-on-time-payments: u0, total-late-payments: u0, 
          average-performance-score: u100, streak-count: u0 }
        (map-get? borrower-performance-stats borrower)
    )
)

(define-read-only (calculate-borrower-reliability (borrower principal))
    (let ((stats (get-borrower-performance-stats borrower)))
        (let (
            (total-payments (+ (+ (get total-early-payments stats) (get total-on-time-payments stats)) (get total-late-payments stats)))
            (positive-payments (+ (get total-early-payments stats) (get total-on-time-payments stats)))
        )
            (if (> total-payments u0)
                (some (/ (* positive-payments u100) total-payments))
                (some u100)
            )
        )
    )
)
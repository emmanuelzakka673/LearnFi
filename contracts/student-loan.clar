;; LearnFi Student Loan Smart Contract
;; Decentralized education funding platform

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-UNAUTHORIZED (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-LOAN-ALREADY-EXISTS (err u104))
(define-constant ERR-LOAN-NOT-ACTIVE (err u105))
(define-constant ERR-INSUFFICIENT-FUNDS (err u106))
(define-constant ERR-INVALID-PARAMS (err u107))
(define-constant ERR-LOAN-FULLY-FUNDED (err u108))
(define-constant ERR-PAYMENT-TOO-SMALL (err u109))

;; Data Variables
(define-data-var next-loan-id uint u1)
(define-data-var platform-fee-rate uint u200) ;; 2% fee
(define-data-var max-loan-amount uint u1000000) ;; 1M microSTX
(define-data-var min-loan-amount uint u10000) ;; 10K microSTX
(define-data-var platform-balance uint u0)

;; Loan Status Enum
(define-constant LOAN-STATUS-PENDING u1)
(define-constant LOAN-STATUS-ACTIVE u2)
(define-constant LOAN-STATUS-FUNDED u3)
(define-constant LOAN-STATUS-COMPLETED u4)
(define-constant LOAN-STATUS-DEFAULTED u5)

;; Data Maps
(define-map loan-applications
  uint
  {
    student: principal,
    amount-requested: uint,
    amount-funded: uint,
    interest-rate: uint, ;; basis points (100 = 1%)
    term-months: uint,
    purpose: (string-ascii 200),
    institution: (string-ascii 100),
    status: uint,
    created-at: uint,
    funded-at: (optional uint),
    monthly-payment: uint,
    total-paid: uint,
    reputation-score: uint
  }
)

(define-map lender-contributions
  { loan-id: uint, lender: principal }
  {
    amount: uint,
    timestamp: uint,
    interest-earned: uint,
    withdrawn: uint
  }
)

(define-map student-profiles
  principal
  {
    total-loans: uint,
    completed-loans: uint,
    reputation-score: uint,
    total-borrowed: uint,
    total-repaid: uint,
    current-loans: uint
  }
)

(define-map lender-profiles
  principal
  {
    total-funded: uint,
    total-loans-funded: uint,
    total-interest-earned: uint,
    reputation-score: uint,
    active-loans: uint
  }
)

(define-map loan-payments
  { loan-id: uint, payment-id: uint }
  {
    amount: uint,
    timestamp: uint,
    student: principal,
    remaining-balance: uint
  }
)

(define-map loan-lenders
  uint
  (list 50 principal)
)

;; Platform statistics
(define-map platform-stats
  (string-ascii 20)
  uint
)

;; Private Functions

;; Helper function to get minimum of two uints
(define-private (min-uint (a uint) (b uint))
  (if (<= a b) a b)
)

;; Helper function to get maximum of two uints
(define-private (max-uint (a uint) (b uint))
  (if (>= a b) a b)
)

;; Calculate monthly payment for a loan (simplified)
(define-private (calculate-monthly-payment (principal-amount uint) (annual-rate uint) (months uint))
  (let (
    (monthly-rate (/ annual-rate u1200)) ;; Convert from basis points to monthly decimal
  )
    (if (is-eq monthly-rate u0)
      (/ principal-amount months)
      ;; Simplified calculation without pow
      (/ (+ principal-amount (/ (* principal-amount annual-rate months) u10000)) months)
    )
  )
)

;; Update student reputation based on payment history
(define-private (update-student-reputation (student principal) (on-time bool))
  (let (
    (current-profile (default-to 
      { total-loans: u0, completed-loans: u0, reputation-score: u750, 
        total-borrowed: u0, total-repaid: u0, current-loans: u0 }
      (map-get? student-profiles student)
    ))
    (new-score (if on-time
      (min-uint u1000 (+ (get reputation-score current-profile) u10))
      (max-uint u300 (- (get reputation-score current-profile) u25))
    ))
  )
    (map-set student-profiles student
      (merge current-profile { reputation-score: new-score })
    )
  )
)

;; Update lender reputation
(define-private (update-lender-reputation (lender principal) (amount uint))
  (let (
    (current-profile (default-to 
      { total-funded: u0, total-loans-funded: u0, total-interest-earned: u0, 
        reputation-score: u750, active-loans: u0 }
      (map-get? lender-profiles lender)
    ))
    (new-score (min-uint u1000 (+ (get reputation-score current-profile) u5)))
  )
    (map-set lender-profiles lender
      (merge current-profile 
        { 
          total-funded: (+ (get total-funded current-profile) amount),
          total-loans-funded: (+ (get total-loans-funded current-profile) u1),
          reputation-score: new-score,
          active-loans: (+ (get active-loans current-profile) u1)
        }
      )
    )
  )
)

;; Public Functions

;; Apply for a student loan
(define-public (apply-for-loan 
  (amount uint) 
  (interest-rate uint) 
  (term-months uint) 
  (purpose (string-ascii 200)) 
  (institution (string-ascii 100))
)
  (let (
    (loan-id (var-get next-loan-id))
    (monthly-payment (calculate-monthly-payment amount interest-rate term-months))
  )
    (asserts! (and (>= amount (var-get min-loan-amount)) 
                   (<= amount (var-get max-loan-amount))) ERR-INVALID-AMOUNT)
    (asserts! (and (>= interest-rate u300) (<= interest-rate u2000)) ERR-INVALID-PARAMS)
    (asserts! (and (>= term-months u6) (<= term-months u120)) ERR-INVALID-PARAMS)
    
    ;; Create loan application
    (map-set loan-applications loan-id
      {
        student: tx-sender,
        amount-requested: amount,
        amount-funded: u0,
        interest-rate: interest-rate,
        term-months: term-months,
        purpose: purpose,
        institution: institution,
        status: LOAN-STATUS-PENDING,
        created-at: stacks-block-height,
        funded-at: none,
        monthly-payment: monthly-payment,
        total-paid: u0,
        reputation-score: (default-to u750 (get reputation-score (map-get? student-profiles tx-sender)))
      }
    )
    
    ;; Update student profile
    (let (
      (current-profile (default-to 
        { total-loans: u0, completed-loans: u0, reputation-score: u750, 
          total-borrowed: u0, total-repaid: u0, current-loans: u0 }
        (map-get? student-profiles tx-sender)
      ))
    )
      (map-set student-profiles tx-sender
        (merge current-profile 
          { 
            total-loans: (+ (get total-loans current-profile) u1),
            current-loans: (+ (get current-loans current-profile) u1)
          }
        )
      )
    )
    
    ;; Increment loan counter
    (var-set next-loan-id (+ loan-id u1))
    
    (ok loan-id)
  )
)

;; Fund a student loan (lenders)
(define-public (fund-loan (loan-id uint) (funding-amount uint))
  (let (
    (loan (unwrap! (map-get? loan-applications loan-id) ERR-NOT-FOUND))
    (current-funded (get amount-funded loan))
    (amount-needed (- (get amount-requested loan) current-funded))
    (actual-funding (min-uint funding-amount amount-needed))
  )
    (asserts! (is-eq (get status loan) LOAN-STATUS-PENDING) ERR-LOAN-NOT-ACTIVE)
    (asserts! (> actual-funding u0) ERR-INVALID-AMOUNT)
    (asserts! (> amount-needed u0) ERR-LOAN-FULLY-FUNDED)
    
    ;; Transfer STX from lender to contract
    (try! (stx-transfer? actual-funding tx-sender (as-contract tx-sender)))
    
    ;; Record lender contribution
    (map-set lender-contributions { loan-id: loan-id, lender: tx-sender }
      {
        amount: actual-funding,
        timestamp: stacks-block-height,
        interest-earned: u0,
        withdrawn: u0
      }
    )
    
    ;; Update loan funding
    (let (
      (new-funded-amount (+ current-funded actual-funding))
      (is-fully-funded (>= new-funded-amount (get amount-requested loan)))
    )
      (map-set loan-applications loan-id
        (merge loan 
          { 
            amount-funded: new-funded-amount,
            status: (if is-fully-funded LOAN-STATUS-FUNDED LOAN-STATUS-PENDING),
            funded-at: (if is-fully-funded (some stacks-block-height) none)
          }
        )
      )
      
      ;; If fully funded, transfer funds to student
      (if is-fully-funded
        (try! (as-contract (stx-transfer? new-funded-amount tx-sender (get student loan))))
        true
      )
    )
    
    ;; Update lender profile
    (update-lender-reputation tx-sender actual-funding)
    
    ;; Update loan lenders list
    (let (
      (current-lenders (default-to (list) (map-get? loan-lenders loan-id)))
    )
      (if (is-none (index-of current-lenders tx-sender))
        (map-set loan-lenders loan-id (unwrap! (as-max-len? (append current-lenders tx-sender) u50) ERR-INVALID-PARAMS))
        true
      )
    )
    
    (ok actual-funding)
  )
)

;; Make a payment on a loan (students)
(define-public (make-payment (loan-id uint) (payment-amount uint))
  (let (
    (loan (unwrap! (map-get? loan-applications loan-id) ERR-NOT-FOUND))
    (remaining-balance (- (get amount-funded loan) (get total-paid loan)))
  )
    (asserts! (is-eq tx-sender (get student loan)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status loan) LOAN-STATUS-FUNDED) ERR-LOAN-NOT-ACTIVE)
    (asserts! (> payment-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= payment-amount (/ (get monthly-payment loan) u2)) ERR-PAYMENT-TOO-SMALL)
    
    ;; Transfer payment from student to contract
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    
    ;; Calculate platform fee
    (let (
      (platform-fee (/ (* payment-amount (var-get platform-fee-rate)) u10000))
      (payment-after-fee (- payment-amount platform-fee))
      (new-total-paid (+ (get total-paid loan) payment-amount))
      (new-balance (- (get amount-funded loan) new-total-paid))
      (is-completed (is-eq new-balance u0))
    )
      ;; Update platform balance
      (var-set platform-balance (+ (var-get platform-balance) platform-fee))
      
      ;; Update loan
      (map-set loan-applications loan-id
        (merge loan 
          { 
            total-paid: new-total-paid,
            status: (if is-completed LOAN-STATUS-COMPLETED (get status loan))
          }
        )
      )
      
      ;; Record payment
      (let (
        (payment-id (+ (get total-paid loan) u1))
      )
        (map-set loan-payments { loan-id: loan-id, payment-id: payment-id }
          {
            amount: payment-amount,
            timestamp: stacks-block-height,
            student: tx-sender,
            remaining-balance: new-balance
          }
        )
      )
      
      ;; Distribute payment to lenders
      (let (
        (lenders (default-to (list) (map-get? loan-lenders loan-id)))
      )
        (fold distribute-payment-to-lender lenders { loan-id: loan-id, total-payment: payment-after-fee, loan-amount: (get amount-funded loan) })
      )
      
      ;; Update student reputation
      (update-student-reputation tx-sender true)
      
      ;; If loan completed, update profiles
      (if is-completed
        (begin
          (let (
            (student-profile (unwrap! (map-get? student-profiles tx-sender) ERR-NOT-FOUND))
          )
            (map-set student-profiles tx-sender
              (merge student-profile 
                { 
                  completed-loans: (+ (get completed-loans student-profile) u1),
                  current-loans: (- (get current-loans student-profile) u1),
                  total-repaid: (+ (get total-repaid student-profile) new-total-paid)
                }
              )
            )
          )
          true
        )
        true
      )
      
      (ok new-balance)
    )
  )
)

;; Helper function to distribute payment to lenders
(define-private (distribute-payment-to-lender 
  (lender principal) 
  (context { loan-id: uint, total-payment: uint, loan-amount: uint })
)
  (let (
    (loan-id (get loan-id context))
    (contribution (map-get? lender-contributions { loan-id: loan-id, lender: lender }))
  )
    (match contribution
      contrib
      (let (
        (lender-share (/ (* (get total-payment context) (get amount contrib)) (get loan-amount context)))
      )
        ;; Update lender contribution with interest earned
        (map-set lender-contributions { loan-id: loan-id, lender: lender }
          (merge contrib { interest-earned: (+ (get interest-earned contrib) lender-share) })
        )
        ;; Transfer payment to lender (ignore result for fold)
        (unwrap-panic (as-contract (stx-transfer? lender-share tx-sender lender)))
      )
      false ;; No contribution found
    )
    context
  )
)

;; Withdraw earned interest (lenders)
(define-public (withdraw-interest (loan-id uint))
  (let (
    (contribution (unwrap! (map-get? lender-contributions { loan-id: loan-id, lender: tx-sender }) ERR-NOT-FOUND))
    (available-amount (- (get interest-earned contribution) (get withdrawn contribution)))
  )
    (asserts! (> available-amount u0) ERR-INSUFFICIENT-FUNDS)
    
    ;; Update withdrawn amount
    (map-set lender-contributions { loan-id: loan-id, lender: tx-sender }
      (merge contribution { withdrawn: (get interest-earned contribution) })
    )
    
    ;; Transfer interest to lender
    (try! (as-contract (stx-transfer? available-amount tx-sender tx-sender)))
    
    (ok available-amount)
  )
)

;; Read-only functions

;; Get loan details
(define-read-only (get-loan-details (loan-id uint))
  (map-get? loan-applications loan-id)
)

;; Get student profile
(define-read-only (get-student-profile (student principal))
  (map-get? student-profiles student)
)

;; Get lender profile  
(define-read-only (get-lender-profile (lender principal))
  (map-get? lender-profiles lender)
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-loans: (- (var-get next-loan-id) u1),
    platform-balance: (var-get platform-balance),
    platform-fee-rate: (var-get platform-fee-rate),
    max-loan-amount: (var-get max-loan-amount),
    min-loan-amount: (var-get min-loan-amount)
  }
)

;; Get lender contribution for a specific loan
(define-read-only (get-lender-contribution (loan-id uint) (lender principal))
  (map-get? lender-contributions { loan-id: loan-id, lender: lender })
)

;; Admin functions (owner only)

;; Update platform fee rate
(define-public (set-platform-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (<= new-rate u1000) ERR-INVALID-PARAMS) ;; Max 10%
    (var-set platform-fee-rate new-rate)
    (ok true)
  )
)

;; Update loan limits
(define-public (set-loan-limits (min-amount uint) (max-amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (> max-amount min-amount) ERR-INVALID-PARAMS)
    (var-set min-loan-amount min-amount)
    (var-set max-loan-amount max-amount)
    (ok true)
  )
)

;; Withdraw platform fees
(define-public (withdraw-platform-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (<= amount (var-get platform-balance)) ERR-INSUFFICIENT-FUNDS)
    (var-set platform-balance (- (var-get platform-balance) amount))
    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER)))
    (ok true)
  )
)

;; title: student-loan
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


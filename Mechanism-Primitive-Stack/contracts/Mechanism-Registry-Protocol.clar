;; Contract: onchain-mechanism-engine
;; Description: A composable on-chain protocol implementing three economically efficient
;; coordination primitives - sealed-bid Vickrey (second-price) auctions for incentive-compatible
;; asset sales, quadratic voting for expressive governance decisions, and priority-scored
;; resource allocation for fair distribution - enabling trustless mechanism design on Stacks.

(define-constant protocol-owner tx-sender)
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-RECORD-ALREADY-EXISTS (err u101))
(define-constant ERR-RECORD-NOT-FOUND (err u102))
(define-constant ERR-INVALID-AMOUNT-VALUE (err u103))
(define-constant ERR-AUCTION-STILL-ACTIVE (err u104))
(define-constant ERR-AUCTION-ALREADY-ENDED (err u105))
(define-constant ERR-BID-BELOW-RESERVE-PRICE (err u106))
(define-constant ERR-BID-ALREADY-SUBMITTED (err u107))
(define-constant ERR-CALLER-IS-NOT-WINNER (err u108))
(define-constant ERR-REWARD-ALREADY-CLAIMED (err u109))
(define-constant ERR-INVALID-BLOCK-DURATION (err u110))
(define-constant ERR-PROPOSAL-STILL-ACTIVE (err u111))
(define-constant ERR-PROPOSAL-ALREADY-ENDED (err u112))
(define-constant ERR-VOTE-ALREADY-CAST (err u113))
(define-constant ERR-INSUFFICIENT-VOTE-CREDITS (err u114))
(define-constant ERR-RESOURCE-POOL-NOT-ACTIVE (err u116))
(define-constant ERR-INVALID-INPUT-DATA (err u117))
(define-constant ERR-EMPTY-STRING-NOT-ALLOWED (err u118))

(define-data-var auction-id-counter uint u0)
(define-data-var proposal-id-counter uint u0)
(define-data-var allocation-id-counter uint u0)
(define-data-var protocol-fee-rate-bps uint u250)

;; Stores all Vickrey sealed-bid auction instances indexed by their generated ID
(define-map auction-registry
    uint
    {
        auction-creator: principal,
        item-description: (string-ascii 100),
        reserve-floor-price: uint,
        auction-start-block: uint,
        auction-end-block: uint,
        leading-bidder: (optional principal),
        leading-bid-amount: uint,
        runner-up-bid-amount: uint,
        is-finalized: bool,
        is-prize-claimed: bool
    }
)

;; Tracks each bidder's sealed commitment and revealed amount per auction
(define-map sealed-bid-registry
    { auction-id: uint, bidder-address: principal }
    {
        revealed-bid-amount: uint,
        bid-commitment-hash: (buff 32),
        has-been-revealed: bool,
        commitment-block-height: uint
    }
)

;; Holds the STX deposit escrowed by each bidder upon bid reveal
(define-map bid-deposit-ledger
    { auction-id: uint, depositing-bidder: principal }
    uint
)

;; Stores all quadratic voting proposals indexed by their generated ID
(define-map voting-proposal-registry
    uint
    {
        proposal-creator: principal,
        proposal-title: (string-ascii 100),
        proposal-description: (string-utf8 500),
        voting-start-block: uint,
        voting-end-block: uint,
        accumulated-votes-for: uint,
        accumulated-votes-against: uint,
        credit-cost-multiplier: uint,
        is-finalized: bool,
        has-passed: bool
    }
)

;; Records each voter's quadratic vote breakdown and credits consumed per proposal
(define-map quadratic-vote-ledger
    { proposal-id: uint, voter-address: principal }
    {
        affirmative-vote-count: uint,
        dissenting-vote-count: uint,
        total-credits-consumed: uint
    }
)

;; Tracks the current voting credit balance held by each participant
(define-map voting-credit-balance
    principal
    uint
)

;; Stores all resource allocation pools indexed by their generated ID
(define-map resource-pool-registry
    uint
    {
        pool-manager: principal,
        resource-identifier: (string-ascii 100),
        total-resource-supply: uint,
        total-resource-allocated: uint,
        distribution-method: (string-ascii 20),
        pool-start-block: uint,
        pool-end-block: uint,
        is-pool-active: bool
    }
)

;; Tracks each principal's resource request and approval status per pool
(define-map resource-request-ledger
    { allocation-id: uint, requesting-principal: principal }
    {
        requested-resource-amount: uint,
        requester-priority-score: uint,
        approved-grant-amount: uint,
        is-request-approved: bool
    }
)

;; Aggregates lifetime usage statistics per mechanism type string
(define-map protocol-activity-stats
    (string-ascii 20)
    {
        lifetime-created-count: uint,
        lifetime-finalized-count: uint,
        lifetime-volume-processed: uint
    }
)

;; Returns the current fee rate in basis points charged by the protocol
(define-read-only (get-protocol-fee-rate)
    (var-get protocol-fee-rate-bps)
)

;; Returns the full auction record for the given auction ID, if it exists
(define-read-only (get-auction-by-id (auction-id uint))
    (map-get? auction-registry auction-id)
)

;; Returns the sealed bid record for a specific bidder in a given auction
(define-read-only (get-sealed-bid (auction-id uint) (bidder-address principal))
    (map-get? sealed-bid-registry { auction-id: auction-id, bidder-address: bidder-address })
)

;; Returns the escrowed deposit amount for a specific bidder in a given auction
(define-read-only (get-bidder-deposit-amount (auction-id uint) (bidder-address principal))
    (default-to u0 (map-get? bid-deposit-ledger { auction-id: auction-id, depositing-bidder: bidder-address }))
)

;; Calculates the actual payment the auction winner owes (second-price rule)
(define-read-only (calculate-winner-payment-amount (auction-id uint))
    (match (map-get? auction-registry auction-id)
        auction-record
            (if (is-eq (get runner-up-bid-amount auction-record) u0)
                (ok (get leading-bid-amount auction-record))
                (ok (get runner-up-bid-amount auction-record))
            )
        ERR-RECORD-NOT-FOUND
    )
)

;; Returns the full proposal record for the given proposal ID, if it exists
(define-read-only (get-proposal-by-id (proposal-id uint))
    (map-get? voting-proposal-registry proposal-id)
)

;; Returns the vote record cast by a specific voter on a given proposal
(define-read-only (get-vote-record (proposal-id uint) (voter-address principal))
    (map-get? quadratic-vote-ledger { proposal-id: proposal-id, voter-address: voter-address })
)

;; Returns the current voting credit balance available to a given principal
(define-read-only (get-available-vote-credits (voter-address principal))
    (default-to u0 (map-get? voting-credit-balance voter-address))
)

;; Computes the quadratic cost for casting a given number of votes on one side
(define-read-only (compute-quadratic-credit-cost (vote-count uint))
    (* vote-count vote-count)
)

;; Returns the full resource pool record for the given allocation ID, if it exists
(define-read-only (get-resource-pool-by-id (allocation-id uint))
    (map-get? resource-pool-registry allocation-id)
)

;; Returns the resource request record for a specific requester in a given pool
(define-read-only (get-resource-request (allocation-id uint) (requesting-principal principal))
    (map-get? resource-request-ledger { allocation-id: allocation-id, requesting-principal: requesting-principal })
)

;; Returns lifetime activity statistics for a given mechanism type identifier
(define-read-only (get-stats-for-mechanism (mechanism-type (string-ascii 20)))
    (default-to
        { lifetime-created-count: u0, lifetime-finalized-count: u0, lifetime-volume-processed: u0 }
        (map-get? protocol-activity-stats mechanism-type)
    )
)

;; Increments the protocol activity counters for a given mechanism type
(define-private (record-mechanism-activity (mechanism-type (string-ascii 20)) (created-delta uint) (volume-delta uint))
    (let
        (
            (current-stats (get-stats-for-mechanism mechanism-type))
        )
        (map-set protocol-activity-stats mechanism-type
            {
                lifetime-created-count: (+ (get lifetime-created-count current-stats) created-delta),
                lifetime-finalized-count: (+ (get lifetime-finalized-count current-stats) (if (> volume-delta u0) u1 u0)),
                lifetime-volume-processed: (+ (get lifetime-volume-processed current-stats) volume-delta)
            }
        )
        true
    )
)

;; Creates a new Vickrey sealed-bid auction for the specified item and duration
(define-public (create-vickrey-auction (item-description (string-ascii 100)) (reserve-floor-price uint) (duration-in-blocks uint))
    (let
        (
            (new-auction-id (+ (var-get auction-id-counter) u1))
            (current-block stacks-block-height)
            (computed-end-block (+ stacks-block-height duration-in-blocks))
        )
        (asserts! (> (len item-description) u0) ERR-EMPTY-STRING-NOT-ALLOWED)
        (asserts! (> duration-in-blocks u0) ERR-INVALID-BLOCK-DURATION)
        (asserts! (> reserve-floor-price u0) ERR-INVALID-AMOUNT-VALUE)

        (map-set auction-registry new-auction-id
            {
                auction-creator: tx-sender,
                item-description: item-description,
                reserve-floor-price: reserve-floor-price,
                auction-start-block: current-block,
                auction-end-block: computed-end-block,
                leading-bidder: none,
                leading-bid-amount: u0,
                runner-up-bid-amount: u0,
                is-finalized: false,
                is-prize-claimed: false
            }
        )

        (var-set auction-id-counter new-auction-id)
        (record-mechanism-activity "auction" u1 u0)
        (ok new-auction-id)
    )
)

;; Submits a sealed commitment hash for a bid without revealing the amount yet
(define-public (submit-sealed-bid-commitment (auction-id uint) (commitment-hash (buff 32)))
    (let
        (
            (auction-record (unwrap! (map-get? auction-registry auction-id) ERR-RECORD-NOT-FOUND))
            (prior-bid (map-get? sealed-bid-registry { auction-id: auction-id, bidder-address: tx-sender }))
        )
        (asserts! (is-eq (len commitment-hash) u32) ERR-INVALID-INPUT-DATA)
        (asserts! (< stacks-block-height (get auction-end-block auction-record)) ERR-AUCTION-ALREADY-ENDED)
        (asserts! (>= stacks-block-height (get auction-start-block auction-record)) ERR-AUCTION-STILL-ACTIVE)
        (asserts! (is-none prior-bid) ERR-BID-ALREADY-SUBMITTED)

        (map-set sealed-bid-registry
            { auction-id: auction-id, bidder-address: tx-sender }
            {
                revealed-bid-amount: u0,
                bid-commitment-hash: commitment-hash,
                has-been-revealed: false,
                commitment-block-height: stacks-block-height
            }
        )

        (ok true)
    )
)

;; Reveals a previously committed bid after the auction ends and escrows the STX amount
(define-public (reveal-committed-bid (auction-id uint) (revealed-amount uint) (salt-value (buff 32)))
    (let
        (
            (auction-record (unwrap! (map-get? auction-registry auction-id) ERR-RECORD-NOT-FOUND))
            (bid-record (unwrap! (map-get? sealed-bid-registry { auction-id: auction-id, bidder-address: tx-sender }) ERR-RECORD-NOT-FOUND))
            (serialized-amount (unwrap! (to-consensus-buff? revealed-amount) ERR-INVALID-INPUT-DATA))
            (serialized-sender (unwrap! (to-consensus-buff? tx-sender) ERR-INVALID-INPUT-DATA))
            (recomputed-hash (sha256 (concat (concat serialized-amount salt-value) serialized-sender)))
        )
        (asserts! (>= stacks-block-height (get auction-end-block auction-record)) ERR-AUCTION-STILL-ACTIVE)
        (asserts! (not (get has-been-revealed bid-record)) ERR-BID-ALREADY-SUBMITTED)
        (asserts! (is-eq recomputed-hash (get bid-commitment-hash bid-record)) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (>= revealed-amount (get reserve-floor-price auction-record)) ERR-BID-BELOW-RESERVE-PRICE)

        (try! (stx-transfer? revealed-amount tx-sender (as-contract tx-sender)))

        (map-set sealed-bid-registry
            { auction-id: auction-id, bidder-address: tx-sender }
            (merge bid-record { revealed-bid-amount: revealed-amount, has-been-revealed: true })
        )

        (map-set bid-deposit-ledger
            { auction-id: auction-id, depositing-bidder: tx-sender }
            revealed-amount
        )

        (try! (update-leading-bidder auction-id revealed-amount tx-sender))

        (ok true)
    )
)

;; Updates the auction's leading bidder and runner-up slots after a new reveal
(define-private (update-leading-bidder (auction-id uint) (new-bid-amount uint) (new-bidder principal))
    (let
        (
            (auction-record (unwrap! (map-get? auction-registry auction-id) ERR-RECORD-NOT-FOUND))
            (current-leader-amount (get leading-bid-amount auction-record))
        )
        (if (> new-bid-amount current-leader-amount)
            (begin
                (map-set auction-registry auction-id
                    (merge auction-record {
                        leading-bidder: (some new-bidder),
                        leading-bid-amount: new-bid-amount,
                        runner-up-bid-amount: current-leader-amount
                    })
                )
                (ok true)
            )
            (if (> new-bid-amount (get runner-up-bid-amount auction-record))
                (begin
                    (map-set auction-registry auction-id
                        (merge auction-record { runner-up-bid-amount: new-bid-amount })
                    )
                    (ok true)
                )
                (ok false)
            )
        )
    )
)

;; Finalizes a completed auction, recording the Vickrey payment amount on-chain
(define-public (finalize-vickrey-auction (auction-id uint))
    (let
        (
            (auction-record (unwrap! (map-get? auction-registry auction-id) ERR-RECORD-NOT-FOUND))
            (vickrey-payment-amount (if (is-eq (get runner-up-bid-amount auction-record) u0)
                                        (get leading-bid-amount auction-record)
                                        (get runner-up-bid-amount auction-record)))
        )
        (asserts! (>= stacks-block-height (get auction-end-block auction-record)) ERR-AUCTION-STILL-ACTIVE)
        (asserts! (not (get is-finalized auction-record)) ERR-REWARD-ALREADY-CLAIMED)
        (asserts! (is-some (get leading-bidder auction-record)) ERR-RECORD-NOT-FOUND)

        (map-set auction-registry auction-id
            (merge auction-record { is-finalized: true })
        )

        (record-mechanism-activity "auction" u0 vickrey-payment-amount)
        (ok vickrey-payment-amount)
    )
)

;; Allows the auction winner to claim the item, paying second price and receiving any refund
(define-public (claim-won-auction-item (auction-id uint))
    (let
        (
            (auction-record (unwrap! (map-get? auction-registry auction-id) ERR-RECORD-NOT-FOUND))
            (confirmed-winner (unwrap! (get leading-bidder auction-record) ERR-CALLER-IS-NOT-WINNER))
            (vickrey-payment-amount (if (is-eq (get runner-up-bid-amount auction-record) u0)
                                        (get leading-bid-amount auction-record)
                                        (get runner-up-bid-amount auction-record)))
            (overpayment-refund-amount (- (get leading-bid-amount auction-record) vickrey-payment-amount))
        )
        (asserts! (is-eq tx-sender confirmed-winner) ERR-CALLER-IS-NOT-WINNER)
        (asserts! (get is-finalized auction-record) ERR-AUCTION-STILL-ACTIVE)
        (asserts! (not (get is-prize-claimed auction-record)) ERR-REWARD-ALREADY-CLAIMED)

        (if (> overpayment-refund-amount u0)
            (try! (as-contract (stx-transfer? overpayment-refund-amount tx-sender confirmed-winner)))
            true
        )

        (try! (as-contract (stx-transfer? vickrey-payment-amount tx-sender (get auction-creator auction-record))))

        (map-set auction-registry auction-id
            (merge auction-record { is-prize-claimed: true })
        )

        (ok true)
    )
)

;; Refunds the full deposit to any losing bidder after the auction is finalized
(define-public (reclaim-losing-bid-deposit (auction-id uint))
    (let
        (
            (auction-record (unwrap! (map-get? auction-registry auction-id) ERR-RECORD-NOT-FOUND))
            (caller-deposit (unwrap! (map-get? bid-deposit-ledger { auction-id: auction-id, depositing-bidder: tx-sender }) ERR-RECORD-NOT-FOUND))
            (current-winner (get leading-bidder auction-record))
            (caller-address tx-sender)
        )
        (asserts! (get is-finalized auction-record) ERR-AUCTION-STILL-ACTIVE)
        (asserts!
            (match current-winner
                winner-address (not (is-eq caller-address winner-address))
                true
            )
            ERR-UNAUTHORIZED-ACCESS
        )

        (map-delete bid-deposit-ledger { auction-id: auction-id, depositing-bidder: caller-address })
        (try! (as-contract (stx-transfer? caller-deposit tx-sender caller-address)))

        (ok true)
    )
)

;; Creates a new quadratic voting proposal with the given parameters and duration
(define-public (create-voting-proposal (proposal-title (string-ascii 100)) (proposal-description (string-utf8 500)) (duration-in-blocks uint) (credit-cost-multiplier uint))
    (let
        (
            (new-proposal-id (+ (var-get proposal-id-counter) u1))
            (current-block stacks-block-height)
            (computed-end-block (+ stacks-block-height duration-in-blocks))
        )
        (asserts! (> (len proposal-title) u0) ERR-EMPTY-STRING-NOT-ALLOWED)
        (asserts! (> (len proposal-description) u0) ERR-EMPTY-STRING-NOT-ALLOWED)
        (asserts! (> duration-in-blocks u0) ERR-INVALID-BLOCK-DURATION)
        (asserts! (> credit-cost-multiplier u0) ERR-INVALID-AMOUNT-VALUE)

        (map-set voting-proposal-registry new-proposal-id
            {
                proposal-creator: tx-sender,
                proposal-title: proposal-title,
                proposal-description: proposal-description,
                voting-start-block: current-block,
                voting-end-block: computed-end-block,
                accumulated-votes-for: u0,
                accumulated-votes-against: u0,
                credit-cost-multiplier: credit-cost-multiplier,
                is-finalized: false,
                has-passed: false
            }
        )

        (var-set proposal-id-counter new-proposal-id)
        (record-mechanism-activity "proposal" u1 u0)
        (ok new-proposal-id)
    )
)

;; Allows a user to purchase voting credits by depositing STX at a 1:1 rate
(define-public (purchase-voting-credits (credit-amount uint))
    (let
        (
            (current-balance (get-available-vote-credits tx-sender))
        )
        (asserts! (> credit-amount u0) ERR-INVALID-AMOUNT-VALUE)

        (try! (stx-transfer? credit-amount tx-sender (as-contract tx-sender)))

        (map-set voting-credit-balance tx-sender (+ current-balance credit-amount))

        (ok true)
    )
)

;; Casts a quadratic vote on a proposal, debiting the quadratic cost in credits
(define-public (cast-quadratic-vote (proposal-id uint) (affirmative-vote-count uint) (dissenting-vote-count uint))
    (let
        (
            (proposal-record (unwrap! (map-get? voting-proposal-registry proposal-id) ERR-RECORD-NOT-FOUND))
            (existing-vote (map-get? quadratic-vote-ledger { proposal-id: proposal-id, voter-address: tx-sender }))
            (for-credit-cost (compute-quadratic-credit-cost affirmative-vote-count))
            (against-credit-cost (compute-quadratic-credit-cost dissenting-vote-count))
            (total-credits-required (* (+ for-credit-cost against-credit-cost) (get credit-cost-multiplier proposal-record)))
            (available-balance (get-available-vote-credits tx-sender))
        )
        (asserts! (<= affirmative-vote-count u1000000) ERR-INVALID-AMOUNT-VALUE)
        (asserts! (<= dissenting-vote-count u1000000) ERR-INVALID-AMOUNT-VALUE)
        (asserts! (< stacks-block-height (get voting-end-block proposal-record)) ERR-PROPOSAL-ALREADY-ENDED)
        (asserts! (>= stacks-block-height (get voting-start-block proposal-record)) ERR-PROPOSAL-STILL-ACTIVE)
        (asserts! (is-none existing-vote) ERR-VOTE-ALREADY-CAST)
        (asserts! (>= available-balance total-credits-required) ERR-INSUFFICIENT-VOTE-CREDITS)

        (map-set quadratic-vote-ledger
            { proposal-id: proposal-id, voter-address: tx-sender }
            {
                affirmative-vote-count: affirmative-vote-count,
                dissenting-vote-count: dissenting-vote-count,
                total-credits-consumed: total-credits-required
            }
        )

        (map-set voting-credit-balance tx-sender (- available-balance total-credits-required))

        (map-set voting-proposal-registry proposal-id
            (merge proposal-record {
                accumulated-votes-for: (+ (get accumulated-votes-for proposal-record) affirmative-vote-count),
                accumulated-votes-against: (+ (get accumulated-votes-against proposal-record) dissenting-vote-count)
            })
        )

        (ok true)
    )
)

;; Finalizes a voting proposal once its period ends, recording whether it passed
(define-public (finalize-voting-proposal (proposal-id uint))
    (let
        (
            (proposal-record (unwrap! (map-get? voting-proposal-registry proposal-id) ERR-RECORD-NOT-FOUND))
            (proposal-outcome (> (get accumulated-votes-for proposal-record) (get accumulated-votes-against proposal-record)))
        )
        (asserts! (>= stacks-block-height (get voting-end-block proposal-record)) ERR-PROPOSAL-STILL-ACTIVE)
        (asserts! (not (get is-finalized proposal-record)) ERR-REWARD-ALREADY-CLAIMED)

        (map-set voting-proposal-registry proposal-id
            (merge proposal-record {
                is-finalized: true,
                has-passed: proposal-outcome
            })
        )

        (record-mechanism-activity "proposal" u0 (+ (get accumulated-votes-for proposal-record) (get accumulated-votes-against proposal-record)))
        (ok proposal-outcome)
    )
)

;; Opens a new resource pool for a named resource with a fixed supply and distribution method
(define-public (open-resource-pool (resource-identifier (string-ascii 100)) (total-resource-supply uint) (distribution-method (string-ascii 20)) (duration-in-blocks uint))
    (let
        (
            (new-allocation-id (+ (var-get allocation-id-counter) u1))
            (current-block stacks-block-height)
            (computed-end-block (+ stacks-block-height duration-in-blocks))
        )
        (asserts! (> (len resource-identifier) u0) ERR-EMPTY-STRING-NOT-ALLOWED)
        (asserts! (> (len distribution-method) u0) ERR-EMPTY-STRING-NOT-ALLOWED)
        (asserts! (> duration-in-blocks u0) ERR-INVALID-BLOCK-DURATION)
        (asserts! (> total-resource-supply u0) ERR-INVALID-AMOUNT-VALUE)

        (map-set resource-pool-registry new-allocation-id
            {
                pool-manager: tx-sender,
                resource-identifier: resource-identifier,
                total-resource-supply: total-resource-supply,
                total-resource-allocated: u0,
                distribution-method: distribution-method,
                pool-start-block: current-block,
                pool-end-block: computed-end-block,
                is-pool-active: true
            }
        )

        (var-set allocation-id-counter new-allocation-id)
        (record-mechanism-activity "allocation" u1 u0)
        (ok new-allocation-id)
    )
)

;; Submits a resource request against an active pool with a stated priority score
(define-public (submit-resource-request (allocation-id uint) (requested-resource-amount uint) (requester-priority-score uint))
    (let
        (
            (pool-record (unwrap! (map-get? resource-pool-registry allocation-id) ERR-RECORD-NOT-FOUND))
            (prior-request (map-get? resource-request-ledger { allocation-id: allocation-id, requesting-principal: tx-sender }))
        )
        (asserts! (<= requester-priority-score u1000000) ERR-INVALID-AMOUNT-VALUE)
        (asserts! (< stacks-block-height (get pool-end-block pool-record)) ERR-PROPOSAL-ALREADY-ENDED)
        (asserts! (get is-pool-active pool-record) ERR-RESOURCE-POOL-NOT-ACTIVE)
        (asserts! (is-none prior-request) ERR-RECORD-ALREADY-EXISTS)
        (asserts! (> requested-resource-amount u0) ERR-INVALID-AMOUNT-VALUE)

        (map-set resource-request-ledger
            { allocation-id: allocation-id, requesting-principal: tx-sender }
            {
                requested-resource-amount: requested-resource-amount,
                requester-priority-score: requester-priority-score,
                approved-grant-amount: u0,
                is-request-approved: false
            }
        )

        (ok true)
    )
)

;; Allows the pool manager to approve a grant amount for a specific resource request
(define-public (approve-resource-request (allocation-id uint) (requester-principal principal) (approved-grant-amount uint))
    (let
        (
            (pool-record (unwrap! (map-get? resource-pool-registry allocation-id) ERR-RECORD-NOT-FOUND))
            (request-record (unwrap! (map-get? resource-request-ledger { allocation-id: allocation-id, requesting-principal: requester-principal }) ERR-RECORD-NOT-FOUND))
            (updated-total-allocated (+ (get total-resource-allocated pool-record) approved-grant-amount))
        )
        (asserts! (not (is-eq requester-principal tx-sender)) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (is-eq tx-sender (get pool-manager pool-record)) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (<= updated-total-allocated (get total-resource-supply pool-record)) ERR-INVALID-AMOUNT-VALUE)
        (asserts! (not (get is-request-approved request-record)) ERR-RECORD-ALREADY-EXISTS)

        (map-set resource-request-ledger
            { allocation-id: allocation-id, requesting-principal: requester-principal }
            (merge request-record {
                approved-grant-amount: approved-grant-amount,
                is-request-approved: true
            })
        )

        (map-set resource-pool-registry allocation-id
            (merge pool-record { total-resource-allocated: updated-total-allocated })
        )

        (record-mechanism-activity "allocation" u0 approved-grant-amount)
        (ok true)
    )
)

;; Closes an active resource pool once its duration has elapsed
(define-public (close-resource-pool (allocation-id uint))
    (let
        (
            (pool-record (unwrap! (map-get? resource-pool-registry allocation-id) ERR-RECORD-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender (get pool-manager pool-record)) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (>= stacks-block-height (get pool-end-block pool-record)) ERR-PROPOSAL-STILL-ACTIVE)
        (asserts! (get is-pool-active pool-record) ERR-RESOURCE-POOL-NOT-ACTIVE)

        (map-set resource-pool-registry allocation-id
            (merge pool-record { is-pool-active: false })
        )

        (ok true)
    )
)

;; Allows the protocol owner to update the fee rate (in basis points, max 10%)
(define-public (set-protocol-fee-rate (updated-fee-rate-bps uint))
    (begin
        (asserts! (is-eq tx-sender protocol-owner) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (<= updated-fee-rate-bps u1000) ERR-INVALID-AMOUNT-VALUE)
        (var-set protocol-fee-rate-bps updated-fee-rate-bps)
        (ok true)
    )
)
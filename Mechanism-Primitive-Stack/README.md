# onchain-mechanism-engine

## Overview

`onchain-mechanism-engine` is a composable on-chain protocol built on the Stacks blockchain that implements three economically efficient coordination primitives: sealed-bid Vickrey auctions, quadratic voting, and priority-scored resource allocation. Together, these mechanisms enable trustless, incentive-compatible coordination without relying on centralized intermediaries.

The contract is written in Clarity and is designed to be deployed on Stacks, leveraging its native STX transfer primitives and block-height-based timing.

---

## Mechanisms

### 1. Vickrey (Second-Price) Sealed-Bid Auctions

A Vickrey auction is an incentive-compatible auction format where the highest bidder wins but pays only the second-highest bid. This design encourages participants to bid their true valuation.

The flow is:

1. The auction creator sets a reserve price and a duration in blocks.
2. Bidders submit a commitment hash (a hash of their bid amount, a salt, and their address) during the active window.
3. After the auction ends, bidders reveal their committed bids by providing the original amount and salt. The contract verifies the hash and escrows the STX.
4. Once all reveals are in, any caller can finalize the auction to record the Vickrey payment amount.
5. The winner calls `claim-won-auction-item` to pay the second-price amount to the creator and receive any overpayment as a refund.
6. Losing bidders call `reclaim-losing-bid-deposit` to retrieve their full escrowed deposits.

### 2. Quadratic Voting

Quadratic voting allows participants to express the intensity of their preferences across governance proposals. The cost of casting votes increases quadratically, meaning casting 3 votes costs 9 credits rather than 3. This prevents any single participant from dominating a vote purely through resource concentration.

The flow is:

1. A proposal creator defines a title, description, duration in blocks, and a credit-cost multiplier.
2. Participants purchase voting credits by depositing STX at a 1:1 rate.
3. Participants cast affirmative and/or dissenting votes. The credit cost is `(votes_for^2 + votes_against^2) * multiplier`.
4. After the voting period, any caller can finalize the proposal. It passes if `accumulated-votes-for > accumulated-votes-against`.

### 3. Priority-Scored Resource Allocation

This mechanism allows a pool manager to open a resource pool with a fixed supply, accept requests from participants with self-reported priority scores, and selectively approve grants until the supply is exhausted.

The flow is:

1. A pool manager opens a pool specifying a resource identifier, total supply, distribution method, and duration.
2. Participants submit requests specifying the amount they need and a priority score.
3. The pool manager reviews requests and approves specific grant amounts. Self-approval is disallowed.
4. Once the pool duration has elapsed, the manager closes the pool.

---

## Public Functions

### Auction Functions

| Function | Description |
|---|---|
| `create-vickrey-auction` | Creates a new sealed-bid auction with a reserve price and block duration. |
| `submit-sealed-bid-commitment` | Submits a hash commitment for a bid without revealing the amount. |
| `reveal-committed-bid` | Reveals a previously committed bid after the auction ends; escrows STX. |
| `finalize-vickrey-auction` | Finalizes a completed auction and records the Vickrey payment amount. |
| `claim-won-auction-item` | Allows the winner to claim the item, paying second price and receiving any refund. |
| `reclaim-losing-bid-deposit` | Refunds the full deposit to a losing bidder after finalization. |

### Voting Functions

| Function | Description |
|---|---|
| `create-voting-proposal` | Creates a new quadratic voting proposal with a title, description, and duration. |
| `purchase-voting-credits` | Deposits STX to receive an equivalent amount of voting credits. |
| `cast-quadratic-vote` | Casts affirmative and/or dissenting votes, debiting the quadratic credit cost. |
| `finalize-voting-proposal` | Finalizes a proposal after its period ends and records whether it passed. |

### Resource Allocation Functions

| Function | Description |
|---|---|
| `open-resource-pool` | Opens a new resource pool with a defined supply and distribution method. |
| `submit-resource-request` | Submits a resource request to an active pool with a priority score. |
| `approve-resource-request` | Allows the pool manager to approve a specific grant amount for a request. |
| `close-resource-pool` | Closes an active pool after its duration has elapsed. |

### Admin Functions

| Function | Description |
|---|---|
| `set-protocol-fee-rate` | Allows the protocol owner to update the fee rate in basis points (max 1000 bps / 10%). |

---

## Read-Only Functions

| Function | Description |
|---|---|
| `get-protocol-fee-rate` | Returns the current protocol fee rate in basis points. |
| `get-auction-by-id` | Returns the full record for a given auction ID. |
| `get-sealed-bid` | Returns the sealed bid record for a specific bidder in a given auction. |
| `get-bidder-deposit-amount` | Returns the escrowed deposit amount for a specific bidder. |
| `calculate-winner-payment-amount` | Calculates the Vickrey (second-price) payment owed by the winner. |
| `get-proposal-by-id` | Returns the full record for a given proposal ID. |
| `get-vote-record` | Returns the vote record cast by a specific voter on a proposal. |
| `get-available-vote-credits` | Returns the current voting credit balance of a given principal. |
| `compute-quadratic-credit-cost` | Returns the quadratic credit cost for a given vote count (`n^2`). |
| `get-resource-pool-by-id` | Returns the full record for a given resource pool ID. |
| `get-resource-request` | Returns the resource request record for a specific requester and pool. |
| `get-stats-for-mechanism` | Returns lifetime activity statistics for a given mechanism type (`"auction"`, `"proposal"`, or `"allocation"`). |

---

## Error Constants

| Constant | Code | Meaning |
|---|---|---|
| `ERR-UNAUTHORIZED-ACCESS` | u100 | Caller is not permitted to perform this action. |
| `ERR-RECORD-ALREADY-EXISTS` | u101 | A record already exists at this key. |
| `ERR-RECORD-NOT-FOUND` | u102 | The requested record does not exist. |
| `ERR-INVALID-AMOUNT-VALUE` | u103 | The provided amount is zero or out of range. |
| `ERR-AUCTION-STILL-ACTIVE` | u104 | The auction has not yet ended. |
| `ERR-AUCTION-ALREADY-ENDED` | u105 | The auction window has closed. |
| `ERR-BID-BELOW-RESERVE-PRICE` | u106 | The revealed bid is below the reserve floor price. |
| `ERR-BID-ALREADY-SUBMITTED` | u107 | A bid commitment or reveal has already been submitted. |
| `ERR-CALLER-IS-NOT-WINNER` | u108 | The caller is not the confirmed auction winner. |
| `ERR-REWARD-ALREADY-CLAIMED` | u109 | The reward or finalization has already been processed. |
| `ERR-INVALID-BLOCK-DURATION` | u110 | The duration in blocks must be greater than zero. |
| `ERR-PROPOSAL-STILL-ACTIVE` | u111 | The proposal or pool period has not yet elapsed. |
| `ERR-PROPOSAL-ALREADY-ENDED` | u112 | The proposal or pool window has closed. |
| `ERR-VOTE-ALREADY-CAST` | u113 | The caller has already voted on this proposal. |
| `ERR-INSUFFICIENT-VOTE-CREDITS` | u114 | The caller does not have enough credits to cast the requested votes. |
| `ERR-RESOURCE-POOL-NOT-ACTIVE` | u116 | The resource pool is not currently active. |
| `ERR-INVALID-INPUT-DATA` | u117 | The provided input data is malformed or invalid. |
| `ERR-EMPTY-STRING-NOT-ALLOWED` | u118 | A required string field was empty. |

---

## Data Maps

| Map | Key | Description |
|---|---|---|
| `auction-registry` | `uint` | Stores all auction instances indexed by ID. |
| `sealed-bid-registry` | `{ auction-id, bidder-address }` | Tracks each bidder's commitment and revealed amount per auction. |
| `bid-deposit-ledger` | `{ auction-id, depositing-bidder }` | Holds the STX deposit escrowed by each bidder upon reveal. |
| `voting-proposal-registry` | `uint` | Stores all quadratic voting proposals indexed by ID. |
| `quadratic-vote-ledger` | `{ proposal-id, voter-address }` | Records each voter's vote breakdown and credits consumed per proposal. |
| `voting-credit-balance` | `principal` | Tracks the current voting credit balance of each participant. |
| `resource-pool-registry` | `uint` | Stores all resource allocation pools indexed by ID. |
| `resource-request-ledger` | `{ allocation-id, requesting-principal }` | Tracks each principal's resource request and approval status per pool. |
| `protocol-activity-stats` | `(string-ascii 20)` | Aggregates lifetime usage statistics per mechanism type. |

---

## Data Variables

| Variable | Initial Value | Description |
|---|---|---|
| `auction-id-counter` | u0 | Auto-incrementing counter for auction IDs. |
| `proposal-id-counter` | u0 | Auto-incrementing counter for proposal IDs. |
| `allocation-id-counter` | u0 | Auto-incrementing counter for allocation pool IDs. |
| `protocol-fee-rate-bps` | u250 | Protocol fee rate in basis points (default 2.5%). |

---

## Bid Commitment Scheme

To submit a sealed bid, the bidder must produce a 32-byte hash as follows:

```
commitment-hash = sha256( concat( concat( consensus-serialize(amount), salt ), consensus-serialize(tx-sender) ) )
```

Where `salt` is a 32-byte random buffer chosen by the bidder. The same `amount` and `salt` must be supplied to `reveal-committed-bid` after the auction ends for the contract to verify authenticity.

---

## Protocol Fee

The protocol owner can update the fee rate via `set-protocol-fee-rate`. The maximum permissible rate is 1000 basis points (10%). The default rate is 250 basis points (2.5%). Note that while the fee rate is stored and tracked on-chain, fee deduction logic is not yet applied to individual transfers and is reserved for future protocol versions.

---
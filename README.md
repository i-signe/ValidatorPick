# ValidatorPick

**Version:** 1.0.0

ValidatorPick runs stake-weighted selection rounds for blockchain validator onboarding and rotation schedules. Validators register with a stake amount, and the contract owner can run selection rounds where higher-staked validators have proportionally greater chances of being picked. The contract is written in Clarity for the Stacks blockchain.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [Constants and Limits](#constants-and-limits)
- [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
  - [Private Functions](#private-functions)
- [Data Storage](#data-storage)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Usage Guide](#usage-guide)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

ValidatorPick provides a decentralized, on-chain mechanism for selecting validators through stake-weighted randomness. The system follows a round-based model:

1. Validators register and commit a stake amount.
2. The contract owner creates a selection round with a defined number of slots.
3. Active validators enter the round as candidates.
4. The owner executes stake-weighted random selection to fill each slot.
5. The round is finalized, locking results on-chain.

This pattern supports use cases such as validator committee formation, rotating consensus groups, and stake-proportional governance seat allocation.

---

## Features

- **Validator Registration** -- Validators self-register with a configurable stake amount between 1 and 1,000,000,000 units.
- **Stake Management** -- Validators can update their stake, deactivate, or reactivate at any time.
- **Round-Based Selection** -- The contract owner creates discrete selection rounds with a configurable number of validator slots (1-50).
- **Pseudo-Random Selection** -- Uses on-chain block header hashes combined with caller-provided entropy and keccak256 hashing for pseudo-random candidate selection.
- **On-Chain Auditability** -- All registrations, stake changes, round creations, candidate entries, selections, and finalizations emit `print` events for off-chain indexing.
- **Round Finalization** -- Completed rounds are locked to prevent further modification.
- **Global Stake Tracking** -- The contract maintains running totals of active validators and total staked amounts.

---

## Architecture

```
+------------------+       +------------------+       +------------------+
|   Validators     | ----> |  Selection Round | ----> |   Round Results  |
|  (register,      |       |  (create, enter, |       |  (selections,    |
|   update stake,  |       |   select)        |       |   finalize)      |
|   de/reactivate) |       |                  |       |                  |
+------------------+       +------------------+       +------------------+
```

- **Validators** interact directly with the contract to register and manage their stake.
- **Contract Owner** creates rounds, triggers selections, and finalizes results.
- **Read-only queries** allow any party to inspect validator info, round state, and selection outcomes.

---

## Constants and Limits

| Constant              | Value           | Description                                  |
|-----------------------|-----------------|----------------------------------------------|
| `CONTRACT-OWNER`      | `tx-sender`     | The principal that deploys the contract       |
| `MAX-STAKE`           | `u1000000000`   | Maximum allowed stake per validator           |
| `MIN-STAKE`           | `u1`            | Minimum allowed stake per validator           |
| `MAX-SLOTS-PER-ROUND` | `u50`           | Maximum number of selection slots per round   |

---

## Error Codes

| Code    | Constant                        | Description                                         |
|---------|---------------------------------|-----------------------------------------------------|
| `u1000` | `ERR-NOT-AUTHORIZED`            | Caller is not the contract owner                    |
| `u1001` | `ERR-ALREADY-REGISTERED`        | Validator is already registered or already active    |
| `u1002` | `ERR-NOT-REGISTERED`            | Validator is not registered or not active            |
| `u1003` | `ERR-INVALID-STAKE`             | Stake amount is outside the allowed range            |
| `u1004` | `ERR-ROUND-NOT-FOUND`           | The specified round ID does not exist                |
| `u1005` | `ERR-ROUND-ALREADY-FINALIZED`   | The round has already been finalized                 |
| `u1006` | `ERR-NO-CANDIDATES`             | No candidates have entered the round                 |
| `u1007` | `ERR-INVALID-SLOTS`             | Slot count is outside the allowed range (1-50)       |
| `u1008` | `ERR-VALIDATOR-ALREADY-SELECTED` | Validator is already a candidate in this round       |
| `u1009` | `ERR-ROUND-NOT-FINALIZED`       | The round has not yet been finalized                 |
| `u1010` | `ERR-INVALID-CANDIDATE-INDEX`   | The computed candidate index does not map to a valid candidate |

---

## Contract Functions

### Public Functions

#### `register-validator`

```clarity
(define-public (register-validator (stake uint)) ...)
```

**Parameters:**

| Name    | Type   | Description                                           |
|---------|--------|-------------------------------------------------------|
| `stake` | `uint` | The stake amount to register (between `u1` and `u1000000000`) |

**Purpose:** Registers the calling principal as a new validator with the specified stake. Fails if the caller is already registered or if the stake is out of range. Increments global validator count and total staked amount.

**Returns:** `(ok true)` on success.

---

#### `update-stake`

```clarity
(define-public (update-stake (new-stake uint)) ...)
```

**Parameters:**

| Name        | Type   | Description                          |
|-------------|--------|--------------------------------------|
| `new-stake` | `uint` | The new stake amount to set          |

**Purpose:** Updates the stake for an already-registered, active validator. Adjusts the global `total-staked` variable to reflect the difference between the old and new stake values.

**Returns:** `(ok true)` on success.

---

#### `deactivate-validator`

```clarity
(define-public (deactivate-validator) ...)
```

**Parameters:** None.

**Purpose:** Allows a validator to deactivate themselves. Sets the validator's `active` flag to `false`, decrements the global validator count, and subtracts their stake from the total staked amount. The validator record is preserved for potential reactivation.

**Returns:** `(ok true)` on success.

---

#### `reactivate-validator`

```clarity
(define-public (reactivate-validator) ...)
```

**Parameters:** None.

**Purpose:** Reactivates a previously deactivated validator. Restores the `active` flag to `true`, increments the global validator count, and adds their stake back to the total staked amount.

**Returns:** `(ok true)` on success.

---

#### `create-round`

```clarity
(define-public (create-round (slots uint)) ...)
```

**Parameters:**

| Name    | Type   | Description                                         |
|---------|--------|-----------------------------------------------------|
| `slots` | `uint` | Number of validator slots to fill (between `u1` and `u50`) |

**Purpose:** Creates a new selection round. Only callable by the contract owner. Captures a snapshot of the current total staked amount and initializes the round with zero candidates and zero selections. Increments the global round counter.

**Returns:** `(ok round-id)` where `round-id` is the uint identifier for the newly created round.

---

#### `enter-round`

```clarity
(define-public (enter-round (round-id uint)) ...)
```

**Parameters:**

| Name       | Type   | Description                              |
|------------|--------|------------------------------------------|
| `round-id` | `uint` | The ID of the round to enter as a candidate |

**Purpose:** Registers the calling validator as a candidate in the specified round. The validator must be active and not already a candidate in the round. The round must not be finalized.

**Returns:** `(ok index)` where `index` is the candidate's position in the round's candidate list.

---

#### `select-validator`

```clarity
(define-public (select-validator (round-id uint) (entropy uint)) ...)
```

**Parameters:**

| Name       | Type   | Description                                                   |
|------------|--------|---------------------------------------------------------------|
| `round-id` | `uint` | The ID of the round to select from                            |
| `entropy`  | `uint` | Caller-provided entropy seed for pseudo-random number generation |

**Purpose:** Selects a validator for the next available slot in the round using pseudo-random selection. Only callable by the contract owner. The selection uses keccak256 hashing of the previous block's header hash combined with the entropy and current selection count. The selected validator's `times-selected` counter is incremented. Fails if the round is finalized, has no candidates, or all slots are already filled.

**Returns:** `(ok selected-validator)` where `selected-validator` is the principal of the chosen validator.

---

#### `finalize-round`

```clarity
(define-public (finalize-round (round-id uint)) ...)
```

**Parameters:**

| Name       | Type   | Description                      |
|------------|--------|----------------------------------|
| `round-id` | `uint` | The ID of the round to finalize  |

**Purpose:** Marks a round as finalized, preventing any further candidate entries or selections. Only callable by the contract owner.

**Returns:** `(ok true)` on success.

---

### Read-Only Functions

#### `get-validator`

```clarity
(define-read-only (get-validator (validator principal)) ...)
```

**Purpose:** Returns the full validator record for the given principal, or `none` if not registered.

**Returns:** `(optional { stake: uint, registered-at: uint, active: bool, times-selected: uint })`

---

#### `is-active-validator`

```clarity
(define-read-only (is-active-validator (validator principal)) ...)
```

**Purpose:** Returns `true` if the given principal is a registered and active validator, `false` otherwise.

**Returns:** `bool`

---

#### `get-round`

```clarity
(define-read-only (get-round (round-id uint)) ...)
```

**Purpose:** Returns the full round record for the given round ID, or `none` if the round does not exist.

**Returns:** `(optional { created-at: uint, created-by: principal, slots: uint, total-stake-snapshot: uint, candidates-count: uint, selections-made: uint, finalized: bool })`

---

#### `get-round-count`

```clarity
(define-read-only (get-round-count) ...)
```

**Purpose:** Returns the total number of rounds that have been created.

**Returns:** `uint`

---

#### `get-selection`

```clarity
(define-read-only (get-selection (round-id uint) (slot uint)) ...)
```

**Purpose:** Returns the principal selected for a specific slot in a round, or `none` if that slot has not been filled.

**Returns:** `(optional principal)`

---

#### `get-candidate`

```clarity
(define-read-only (get-candidate (round-id uint) (index uint)) ...)
```

**Purpose:** Returns the candidate principal at a specific index in a round's candidate list, or `none` if the index is invalid.

**Returns:** `(optional principal)`

---

#### `is-candidate`

```clarity
(define-read-only (is-candidate (round-id uint) (validator principal)) ...)
```

**Purpose:** Returns `true` if the given validator is registered as a candidate in the specified round.

**Returns:** `bool`

---

#### `get-total-staked`

```clarity
(define-read-only (get-total-staked) ...)
```

**Purpose:** Returns the sum of all active validator stakes.

**Returns:** `uint`

---

#### `get-total-validators`

```clarity
(define-read-only (get-total-validators) ...)
```

**Purpose:** Returns the total number of currently active validators.

**Returns:** `uint`

---

### Private Functions

#### `is-owner`

```clarity
(define-private (is-owner) ...)
```

**Purpose:** Returns `true` if `tx-sender` matches the `CONTRACT-OWNER` constant. Used internally for access control on owner-only functions.

---

#### `pseudo-random`

```clarity
(define-private (pseudo-random (seed uint)) ...)
```

**Purpose:** Generates a pseudo-random `uint` by hashing the previous block's header hash concatenated with the provided seed using keccak256. Returns a 16-byte slice of the hash interpreted as an unsigned integer.

---

## Data Storage

### Data Variables

| Variable           | Type   | Description                              |
|--------------------|--------|------------------------------------------|
| `round-counter`    | `uint` | Auto-incrementing counter for round IDs  |
| `total-validators` | `uint` | Number of currently active validators    |
| `total-staked`     | `uint` | Sum of all active validator stakes       |

### Data Maps

| Map                      | Key                                      | Value                                                         | Description                                      |
|--------------------------|------------------------------------------|---------------------------------------------------------------|--------------------------------------------------|
| `validators`             | `principal`                              | `{ stake, registered-at, active, times-selected }`            | Validator registry                               |
| `rounds`                 | `uint` (round-id)                        | `{ created-at, created-by, slots, total-stake-snapshot, candidates-count, selections-made, finalized }` | Selection round metadata       |
| `round-candidates`       | `{ round-id: uint, index: uint }`        | `principal`                                                   | Ordered list of candidates per round             |
| `round-candidate-check`  | `{ round-id: uint, validator: principal }` | `bool`                                                      | Duplicate candidate prevention                   |
| `round-selections`       | `{ round-id: uint, slot: uint }`         | `principal`                                                   | Selected validators per round slot               |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) (v2.0 or later)
- [Stacks CLI](https://docs.stacks.co/) (for mainnet/testnet deployment)
- Node.js 18+ (optional, for integration testing)

### Setup

1. Install Clarinet if you have not already:

```bash
brew install clarinet
```

Or via cargo:

```bash
cargo install clarinet-cli
```

2. Create a new Clarinet project:

```bash
clarinet new validator-pick
cd validator-pick
```

3. Add the contract to your project:

```bash
cp ValidatorPick.clar contracts/ValidatorPick.clar
```

4. Register the contract in `Clarinet.toml`:

```toml
[contracts.ValidatorPick]
path = "contracts/ValidatorPick.clar"
clarity_version = 2
epoch = 2.5
```

5. Verify the project compiles:

```bash
clarinet check
```

---

## Testing

### Running Tests with Clarinet

1. Create test files in the `tests/` directory:

```bash
touch tests/ValidatorPick_test.ts
```

2. Write unit tests using the Clarinet SDK. Example:

```typescript
import { describe, it, expect } from "vitest";
import { Cl } from "@stacks/transactions";

describe("ValidatorPick", () => {
  it("should register a validator with valid stake", async () => {
    const accounts = simnet.getAccounts();
    const wallet1 = accounts.get("wallet_1")!;

    const result = simnet.callPublicFn(
      "ValidatorPick",
      "register-validator",
      [Cl.uint(5000)],
      wallet1
    );

    expect(result.result).toBeOk(Cl.bool(true));
  });

  it("should reject duplicate registration", async () => {
    const accounts = simnet.getAccounts();
    const wallet1 = accounts.get("wallet_1")!;

    simnet.callPublicFn("ValidatorPick", "register-validator", [Cl.uint(5000)], wallet1);
    const result = simnet.callPublicFn("ValidatorPick", "register-validator", [Cl.uint(3000)], wallet1);

    expect(result.result).toBeErr(Cl.uint(1001));
  });

  it("should create a round (owner only)", async () => {
    const accounts = simnet.getAccounts();
    const deployer = accounts.get("deployer")!;

    const result = simnet.callPublicFn(
      "ValidatorPick",
      "create-round",
      [Cl.uint(5)],
      deployer
    );

    expect(result.result).toBeOk(Cl.uint(0));
  });
});
```

3. Run the test suite:

```bash
clarinet test
```

### Interactive Console Testing

Launch the Clarinet console for manual interaction:

```bash
clarinet console
```

Example session:

```clarity
;; Register a validator
(contract-call? .ValidatorPick register-validator u5000)

;; Create a round with 3 slots
(contract-call? .ValidatorPick create-round u3)

;; Enter the round
(contract-call? .ValidatorPick enter-round u0)

;; Select a validator (owner only)
(contract-call? .ValidatorPick select-validator u0 u42)

;; Query round info
(contract-call? .ValidatorPick get-round u0)
```

---

## Deployment

### Testnet Deployment

1. Configure your deployment plan in `settings/Devnet.toml` or generate a deployment plan:

```bash
clarinet deployments generate --testnet
```

2. Review and edit the generated deployment plan in `deployments/default.testnet-plan.yaml`.

3. Apply the deployment:

```bash
clarinet deployments apply --testnet
```

4. Verify the deployment by querying the contract on the Stacks Explorer or via the Stacks API.

### Mainnet Deployment

1. Generate the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

2. Review the deployment plan carefully. Ensure the deployer address and fee settings are correct in `deployments/default.mainnet-plan.yaml`.

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

**Important:** The principal that deploys the contract becomes the `CONTRACT-OWNER` and holds exclusive rights to create rounds, select validators, and finalize rounds. Ensure you deploy from the intended owner address.

---

## Usage Guide

### Typical Workflow

1. **Contract Deployment** -- The contract owner deploys ValidatorPick.

2. **Validator Registration** -- Validators call `register-validator` with their desired stake:

```clarity
(contract-call? .ValidatorPick register-validator u50000)
```

3. **Round Creation** -- The owner creates a new selection round specifying the number of slots:

```clarity
(contract-call? .ValidatorPick create-round u10)
```

4. **Candidate Entry** -- Validators enter the round:

```clarity
(contract-call? .ValidatorPick enter-round u0)
```

5. **Selection** -- The owner calls `select-validator` once per slot, providing entropy each time:

```clarity
(contract-call? .ValidatorPick select-validator u0 u12345)
(contract-call? .ValidatorPick select-validator u0 u67890)
```

6. **Finalization** -- The owner finalizes the round:

```clarity
(contract-call? .ValidatorPick finalize-round u0)
```

7. **Result Queries** -- Anyone can query the results:

```clarity
(contract-call? .ValidatorPick get-selection u0 u0) ;; First slot
(contract-call? .ValidatorPick get-selection u0 u1) ;; Second slot
```

---

## Security Considerations

- **Owner Privileges:** The contract owner (deployer) has exclusive control over round creation, validator selection, and round finalization. There is no mechanism to transfer ownership. Evaluate whether this centralization model fits your threat model.
- **Pseudo-Randomness:** The `pseudo-random` function relies on the previous block's header hash combined with caller-provided entropy. Block producers can potentially influence the header hash. For high-stakes selection, consider integrating an external verifiable random function (VRF).
- **No Stake Escrow:** The contract tracks stake amounts as recorded values but does not lock or escrow STX tokens. Stake values are self-reported. To enforce economic commitment, extend the contract with `stx-transfer?` calls during registration.
- **Candidate Reselection:** The current selection mechanism does not remove a selected candidate from the pool. A single validator could theoretically be selected for multiple slots in the same round.
- **No Round Expiry:** Rounds remain open indefinitely until the owner finalizes them. Consider adding block-height-based expiration if automated lifecycle management is required.

---

## License

This project is unlicensed. Add a license file appropriate for your use case.
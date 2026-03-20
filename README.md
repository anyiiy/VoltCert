# VoltCert

A Clarity smart contract deployed on the Stacks blockchain that operates as a renewable energy certificate (REC) registry. Each certificate represents exactly one megawatt-hour (MWh) of verifiable renewable electricity generation. The registry prevents double-counting by maintaining a tamper-proof on-chain ledger of certificate issuance, ownership, transfer, and permanent retirement.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Energy Source Types](#energy-source-types)
- [Contract Architecture](#contract-architecture)
  - [Data Storage](#data-storage)
  - [Access Control Roles](#access-control-roles)
- [Contract Functions](#contract-functions)
  - [Admin Functions](#admin-functions)
  - [Certificate Issuance](#certificate-issuance)
  - [Certificate Transfer](#certificate-transfer)
  - [Certificate Retirement](#certificate-retirement)
  - [Read-Only Queries](#read-only-queries)
- [Error Reference](#error-reference)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

VoltCert solves the fundamental credibility problem in voluntary and compliance renewable energy markets: proving that a specific megawatt-hour of clean electricity was actually generated and has not been claimed by more than one party. By recording every certificate on the Stacks blockchain, VoltCert makes the full audit trail publicly verifiable and immutable.

The typical lifecycle of a certificate is:

1. An energy generator is registered by the contract owner or an approved auditor.
2. An approved auditor mints one or more certificates against that generator's verified production.
3. The certificate is held or transferred between market participants.
4. The final holder retires the certificate, permanently locking in their renewable energy claim.

---

## Features

- On-chain issuance of renewable energy certificates, each representing 1 MWh of clean generation.
- Support for seven distinct energy source types: solar, wind, hydro, geothermal, biomass, tidal, and other.
- Permissioned auditor registry — only contract-owner-approved auditors may mint certificates.
- Registered generator profiles with active/suspended status management.
- Single certificate minting and batch minting of up to 50 certificates per transaction.
- Operator approval system allowing owners to delegate transfer authority.
- Permanent certificate retirement with an optional memo field for claim documentation.
- Emergency cancellation by the contract owner without retirement credit.
- Emergency pause switch to halt all issuance activity.
- Per-owner certificate index for efficient portfolio lookups.
- Per-generator vintage-year MWh accumulation tracking.
- Global registry statistics for total issued, active, and retired MWh.
- Human-readable energy type label resolver.

---

## Energy Source Types

| Code | Constant | Label |
|------|----------|-------|
| 1 | `ENERGY-SOLAR` | solar |
| 2 | `ENERGY-WIND` | wind |
| 3 | `ENERGY-HYDRO` | hydro |
| 4 | `ENERGY-GEO` | geothermal |
| 5 | `ENERGY-BIO` | biomass |
| 6 | `ENERGY-TIDAL` | tidal |
| 7 | `ENERGY-OTHER` | other |

---

## Contract Architecture

### Data Storage

| Store | Type | Description |
|-------|------|-------------|
| `total-certs-issued` | data-var | Monotonically increasing counter; doubles as next certificate ID |
| `total-active-mwh` | data-var | Cumulative MWh across all active (non-retired, non-cancelled) certificates |
| `total-retired-mwh` | data-var | Cumulative MWh across all retired certificates |
| `contract-paused` | data-var | Emergency pause flag; blocks all issuance when true |
| `generators` | map | Generator profiles keyed by principal |
| `auditors` | map | Approved auditor records keyed by principal |
| `certificates` | map | Full certificate records keyed by certificate ID |
| `owner-cert-ids` | map | List of certificate IDs held by each principal (up to 500) |
| `generator-vintage-mwh` | map | Cumulative MWh per generator per vintage year |
| `operator-approvals` | map | Delegated transfer permissions keyed by (owner, operator) pair |

### Access Control Roles

| Role | Description |
|------|-------------|
| Contract Owner | The `tx-sender` at deployment. Can add/remove auditors, register generators, suspend generators, cancel certificates, and pause the contract. |
| Auditor | A principal approved by the contract owner. Can register generators and mint certificates. |
| Certificate Owner | The principal currently holding a certificate. Can transfer and retire their own certificates. |
| Operator | A principal granted transfer authority by a certificate owner via `set-operator-approval`. |

---

## Contract Functions

### Admin Functions

#### `set-paused`

```
(set-paused (paused bool)) -> (response bool uint)
```

Pauses or unpauses the contract. When paused, all `mint` and `batch-mint` calls are rejected. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `paused` | bool | `true` to halt issuance, `false` to resume |

---

#### `add-auditor`

```
(add-auditor (auditor principal)) -> (response bool uint)
```

Registers a new auditor who is then permitted to mint certificates and register generators. Only the contract owner may call this function. A given principal may only be added once.

| Parameter | Type | Description |
|-----------|------|-------------|
| `auditor` | principal | The Stacks address to approve as an auditor |

---

#### `remove-auditor`

```
(remove-auditor (auditor principal)) -> (response bool uint)
```

Deactivates an existing auditor, preventing further minting activity. The auditor record is retained with `active: false`. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `auditor` | principal | The Stacks address of the auditor to deactivate |

---

#### `register-generator`

```
(register-generator
  (generator   principal)
  (name        (string-ascii 80))
  (location    (string-ascii 120))
  (energy-type uint)
) -> (response bool uint)
```

Creates a generator profile that certificates can be minted against. May be called by the contract owner or any active auditor. A principal may only be registered once.

| Parameter | Type | Description |
|-----------|------|-------------|
| `generator` | principal | The address representing the energy producer |
| `name` | string-ascii 80 | Human-readable name of the facility |
| `location` | string-ascii 120 | Physical location or geographic descriptor |
| `energy-type` | uint | One of the `ENERGY-*` constants (1–7) |

---

#### `set-generator-status`

```
(set-generator-status (generator principal) (active bool)) -> (response bool uint)
```

Suspends or reactivates a registered generator. Suspended generators cannot have new certificates minted against them. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `generator` | principal | The address of the generator |
| `active` | bool | `true` to reactivate, `false` to suspend |

---

### Certificate Issuance

#### `mint`

```
(mint
  (generator    principal)
  (recipient    principal)
  (mwh          uint)
  (energy-type  uint)
  (vintage-year uint)
  (location     (string-ascii 120))
) -> (response uint uint)
```

Issues a single renewable energy certificate and assigns it to the specified recipient. Returns the newly assigned certificate ID on success. May only be called by the contract owner or an active auditor. The contract must not be paused. The generator must be registered and active. MWh must be between 1 and 1,000,000 inclusive.

| Parameter | Type | Description |
|-----------|------|-------------|
| `generator` | principal | The registered energy producer |
| `recipient` | principal | The initial certificate holder |
| `mwh` | uint | Megawatt-hours represented (1 to 1,000,000) |
| `energy-type` | uint | Energy source type code (1–7) |
| `vintage-year` | uint | Calendar year in which the energy was generated |
| `location` | string-ascii 120 | Location descriptor for the generation facility |

---

#### `batch-mint`

```
(batch-mint
  (generator    principal)
  (energy-type  uint)
  (vintage-year uint)
  (location     (string-ascii 120))
  (entries      (list 50 { recipient: principal, mwh: uint }))
) -> (response (list 50 uint) uint)
```

Issues up to 50 certificates in a single transaction. All certificates in the batch share the same generator, energy type, vintage year, and location. Each entry in the list specifies an individual recipient and MWh amount. Returns a list of the newly assigned certificate IDs. Access and validation rules are identical to `mint`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `generator` | principal | The registered energy producer |
| `energy-type` | uint | Energy source type code (1–7) |
| `vintage-year` | uint | Calendar year of generation |
| `location` | string-ascii 120 | Location descriptor |
| `entries` | list of `{ recipient, mwh }` | Between 1 and 50 recipient/MWh pairs |

---

### Certificate Transfer

#### `set-operator-approval`

```
(set-operator-approval (operator principal) (approved bool)) -> (response bool uint)
```

Grants or revokes an operator's permission to transfer certificates on behalf of the caller. Self-approval is not permitted.

| Parameter | Type | Description |
|-----------|------|-------------|
| `operator` | principal | The address to approve or revoke |
| `approved` | bool | `true` to grant approval, `false` to revoke |

---

#### `transfer`

```
(transfer (cert-id uint) (new-owner principal)) -> (response bool uint)
```

Transfers a certificate to a new owner. The caller must be the current certificate owner or a principal approved via `set-operator-approval`. The certificate must be in `STATUS-ACTIVE`. Transferring to the current owner is not permitted.

| Parameter | Type | Description |
|-----------|------|-------------|
| `cert-id` | uint | The ID of the certificate to transfer |
| `new-owner` | principal | The recipient's Stacks address |

---

### Certificate Retirement

#### `retire`

```
(retire (cert-id uint) (memo (string-ascii 160))) -> (response bool uint)
```

Permanently retires a certificate, locking in the holder's renewable energy claim. Only the current certificate owner may retire. Once retired, the certificate cannot be transferred or retired again. The MWh value is moved from `total-active-mwh` to `total-retired-mwh`. An optional memo may be recorded to document the specific offset or compliance claim.

| Parameter | Type | Description |
|-----------|------|-------------|
| `cert-id` | uint | The ID of the certificate to retire |
| `memo` | string-ascii 160 | Optional descriptive note (may be empty string) |

---

#### `cancel`

```
(cancel (cert-id uint)) -> (response bool uint)
```

Emergency admin action that cancels an active certificate without crediting a retirement. Used to invalidate fraudulent or erroneously issued certificates. Only the contract owner may call this function. The MWh is removed from `total-active-mwh` but is not added to `total-retired-mwh`. The retirement memo is set to `"cancelled-by-admin"`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `cert-id` | uint | The ID of the certificate to cancel |

---

### Read-Only Queries

#### `get-certificate`

```
(get-certificate (cert-id uint)) -> (optional { ... })
```

Returns the full certificate record for the given ID, or `none` if not found.

---

#### `get-cert-status`

```
(get-cert-status (cert-id uint)) -> (response uint uint)
```

Returns the numeric status code of a certificate: `1` (active), `2` (retired), or `3` (cancelled).

---

#### `is-cert-active`

```
(is-cert-active (cert-id uint)) -> bool
```

Returns `true` if the certificate exists and its status is `STATUS-ACTIVE`, otherwise `false`.

---

#### `get-cert-owner`

```
(get-cert-owner (cert-id uint)) -> (response principal uint)
```

Returns the principal currently holding the certificate.

---

#### `get-owner-certs`

```
(get-owner-certs (owner principal)) -> { cert-ids: (list 500 uint) }
```

Returns all certificate IDs ever assigned to the given address, including retired certificates still in their history. Up to 500 IDs per holder.

---

#### `get-generator`

```
(get-generator (generator principal)) -> (optional { ... })
```

Returns the full generator profile for the given address, or `none` if not registered.

---

#### `get-auditor`

```
(get-auditor (auditor principal)) -> (optional { approved-at: uint, active: bool })
```

Returns the auditor record for the given address, or `none` if not found.

---

#### `get-generator-vintage-mwh`

```
(get-generator-vintage-mwh (generator principal) (vintage-year uint)) -> { total-mwh: uint }
```

Returns the cumulative MWh issued by a specific generator for a given vintage year.

---

#### `is-operator-approved`

```
(is-operator-approved (owner principal) (operator principal)) -> bool
```

Returns `true` if the operator has been granted transfer authority by the owner.

---

#### `get-registry-stats`

```
(get-registry-stats) -> { total-certs-issued: uint, total-active-mwh: uint, total-retired-mwh: uint, contract-paused: bool }
```

Returns a summary of the registry's current state.

---

#### `energy-type-label`

```
(energy-type-label (energy-type uint)) -> (string-ascii 10)
```

Resolves a numeric energy type code to its human-readable label. Returns `"unknown"` for unrecognized values.

---

## Error Reference

| Code | Constant | Cause |
|------|----------|-------|
| u100 | `ERR-NOT-AUTHORIZED` | Caller does not have the required role |
| u101 | `ERR-ALREADY-REGISTERED` | Generator or auditor already exists in the registry |
| u102 | `ERR-NOT-REGISTERED` | Generator is not found in the registry |
| u103 | `ERR-CERT-NOT-FOUND` | Certificate ID does not exist |
| u104 | `ERR-CERT-ALREADY-RETIRED` | Certificate has already been retired |
| u105 | `ERR-CERT-ALREADY-TRANSFERRED` | Reserved for future use |
| u106 | `ERR-NOT-CERT-OWNER` | Caller is not the owner or an approved operator |
| u107 | `ERR-INVALID-ENERGY-TYPE` | Energy type code is outside the range 1–7 |
| u108 | `ERR-INVALID-MWH` | MWh value is zero or exceeds 1,000,000 |
| u109 | `ERR-INVALID-RECIPIENT` | Recipient is the contract address |
| u110 | `ERR-GENERATOR-SUSPENDED` | Generator has been suspended and cannot receive new certs |
| u111 | `ERR-BATCH-TOO-LARGE` | Batch entry list is empty or exceeds 50 |
| u112 | `ERR-CERT-NOT-ACTIVE` | Certificate is retired or cancelled; operation not allowed |
| u113 | `ERR-ALREADY-APPROVED` | Auditor has already been added |
| u114 | `ERR-APPROVAL-NOT-FOUND` | Auditor record not found; cannot remove |
| u115 | `ERR-CANNOT-SELF-TRANSFER` | Transfer target or operator approval target is the caller |

---

## Installation

### Prerequisites

- [Clarinet](https://docs.hiro.so/clarinet/getting-started) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for Clarinet JS SDK tests)
- A Stacks wallet with STX for mainnet or testnet deployment

### Install Clarinet

```bash
# macOS via Homebrew
brew install clarinet

# Or via cargo
cargo install clarinet

# Verify installation
clarinet --version
```

### Clone and Initialize

```bash
git clone https://github.com/your-org/voltcert.git
cd voltcert
```

### Project Structure

```
voltcert/
  contracts/
    voltcert.clar        # Main contract source
  tests/
    voltcert_test.ts     # Clarinet test suite
  Clarinet.toml          # Project configuration
  settings/
    Devnet.toml
    Testnet.toml
    Mainnet.toml
```

### Clarinet.toml Configuration

```toml
[project]
name = "voltcert"
requirements = []

[contracts.voltcert]
path = "contracts/voltcert.clar"
clarity_version = 3
epoch = "3.0"
```

### Check Contract Syntax

```bash
clarinet check
```

---

## Testing

Run the full test suite against the Clarinet simnet:

```bash
clarinet test
```

Run a specific test file:

```bash
clarinet test tests/voltcert_test.ts
```

Open the interactive Clarinet console to call functions manually:

```bash
clarinet console
```

Example console session:

```clarity
;; Add an auditor
(contract-call? .voltcert add-auditor 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)

;; Register a generator
(contract-call? .voltcert register-generator
  'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG
  "Sunridge Solar Farm"
  "Nevada, USA"
  u1)

;; Mint a certificate
(contract-call? .voltcert mint
  'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG
  'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC
  u500
  u1
  u2025
  "Nevada, USA")
```

---

## Deployment

### Testnet Deployment

1. Configure your testnet deployer account in `settings/Testnet.toml`:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase goes here ..."
```

2. Ensure the deployer account has sufficient STX. Obtain testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Deploy via Clarinet:

```bash
clarinet deployments apply --testnet
```

4. Confirm deployment by looking up the contract on the [Stacks Testnet Explorer](https://explorer.hiro.so/?chain=testnet).

### Mainnet Deployment

1. Configure your mainnet deployer account in `settings/Mainnet.toml`:

```toml
[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase goes here ..."
```

2. Generate and review the deployment plan before applying:

```bash
clarinet deployments generate --mainnet
clarinet deployments apply --mainnet
```

3. Confirm the transaction is anchored and the contract is live on the [Stacks Mainnet Explorer](https://explorer.hiro.so/).

### Post-Deployment Setup

After deployment, perform the following initialization steps using the deployer account (which becomes the contract owner):

1. Add at least one trusted auditor:

```clarity
(contract-call? .voltcert add-auditor '<AUDITOR-ADDRESS>)
```

2. Register the first energy generator (can also be done by the auditor):

```clarity
(contract-call? .voltcert register-generator
  '<GENERATOR-ADDRESS>
  "Facility Name"
  "Location, Country"
  u1)
```

3. Verify the registry is live and unpaused:

```clarity
(contract-call? .voltcert get-registry-stats)
```

---

## Usage Examples

### Issue a Single Certificate

```clarity
;; Auditor mints 250 MWh of wind energy for vintage year 2025
(contract-call? .voltcert mint
  'SP2GENERATOR...
  'SP3RECIPIENT...
  u250
  u2
  u2025
  "West Texas Wind Farm")
```

### Issue a Batch of Certificates

```clarity
(contract-call? .voltcert batch-mint
  'SP2GENERATOR...
  u1
  u2025
  "Mojave Solar Array"
  (list
    { recipient: 'SP3BUYER1..., mwh: u100 }
    { recipient: 'SP3BUYER2..., mwh: u200 }
    { recipient: 'SP3BUYER3..., mwh: u150 }))
```

### Transfer a Certificate

```clarity
;; Direct transfer by the owner
(contract-call? .voltcert transfer u1 'SP3NEWOWNER...)

;; Approve an operator first
(contract-call? .voltcert set-operator-approval 'SP3BROKER... true)

;; Operator performs the transfer on owner's behalf
(contract-call? .voltcert transfer u1 'SP3NEWOWNER...)
```

### Retire a Certificate

```clarity
;; Lock in the renewable energy claim with documentation
(contract-call? .voltcert retire u1 "2025 annual sustainability report - Scope 2 offset")
```

### Query Registry State

```clarity
;; Get a specific certificate
(contract-call? .voltcert get-certificate u1)

;; Get all certificate IDs held by an address
(contract-call? .voltcert get-owner-certs 'SP3HOLDER...)

;; Get registry-wide statistics
(contract-call? .voltcert get-registry-stats)

;; Check cumulative generation by a producer in a vintage year
(contract-call? .voltcert get-generator-vintage-mwh 'SP2GENERATOR... u2025)
```

---

## Security Considerations

- **Contract ownership is immutable.** The `CONTRACT-OWNER` constant is bound at deployment to `tx-sender` and cannot be transferred. Deploy from a wallet whose private key is stored securely.
- **Auditor privilege is significant.** Approved auditors can mint certificates representing large MWh quantities. Audit the processes and identity verification behind each auditor approval.
- **Owner certificate index is append-only.** The `owner-cert-ids` map records all certificates ever assigned to an address, including retired ones. This is by design for audit purposes but means old entries are never removed.
- **Batch variables are global.** The `batch-generator`, `batch-energy-type`, `batch-vintage-year`, and `batch-location` data vars are temporary state used by `batch-mint`. Clarity's atomic transaction semantics ensure there is no concurrency risk, but they should not be relied upon as persistent storage.
- **No MWh validation per entry in batch-mint.** Individual MWh values within a `batch-mint` entries list are not range-validated in the current implementation. Auditors should enforce per-entry MWh limits off-chain before submitting batch transactions.
- **Owner index cap.** Each address can hold a maximum of 500 certificate IDs in their index. Attempts to append a 501st entry will cause `add-cert-to-owner-index` to panic via `unwrap-panic`. For high-volume holders, consider distributing certificates across multiple addresses.
- **Emergency pause.** The `set-paused` function allows the contract owner to halt all new issuance without affecting existing certificates, transfers, or retirements.

---

## License

This project is released under the MIT License.
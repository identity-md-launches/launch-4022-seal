# Seal (SEAL)

A fixed-supply ERC-20 implemented in [`src/Seal.sol`](src/Seal.sol). The constructor
mints the entire supply once to its immediate caller (`msg.sender`). During an
IdentityMD launch, that caller is the launch factory.

| Parameter | Value |
| --- | --- |
| Solidity contract | `Seal` |
| Token name | `Seal` |
| Symbol | `SEAL` |
| Decimals | `18` |
| Supply in whole tokens | `1,000,000,000` |
| Supply in smallest units | `1000000000000000000000000000` (`10^27`) |
| Supply constant | `INITIAL_SUPPLY` |
| Constructor arguments | None |
| Constructor ETH value | `0` |
| Initial recipient | Immediate deployer; the factory for this launch |
| Launch chain | Ethereum, chain ID `1` |
| Application contracts | None |

## Behavior and assumptions

The request is interpreted as a standard ERC-20 with no transfer fees, rebasing,
vesting, transfer limits, burns, or administrative extensions. Every successful
transfer debits and credits exactly the specified amount. Transfers to contract
addresses make no external call or recipient callback.

- Supply and metadata cannot change after construction. There is no public mint,
  burn, initializer, owner, pause, blocklist, seizure, or upgrade function.
- `transfer`, `approve`, and `transferFrom` return `true` on success and revert
  with OpenZeppelin ERC-20 custom errors on invalid input or insufficient funds
  or allowance. Failed operations leave balances and allowances unchanged.
- Transfers to the zero address and approvals to the zero spender revert.
  Zero-value transfers between valid addresses succeed and emit `Transfer`.
  Self-transfers still require sufficient balance.
- `approve` replaces an allowance. `transferFrom` spends the caller's allowance
  even when the caller is the holder. An allowance of `type(uint256).max` is
  treated as unlimited and is not reduced by spending.
- `Transfer` is emitted on minting and transfers; `Approval` is emitted by
  `approve`. This OpenZeppelin version does not emit `Approval` when spending
  allowance through `transferFrom`; integrations should query `allowance`.
- The contract accepts no ordinary ETH payment and has no asset recovery method.
  Tokens sent to the token contract itself, or to another address unable to move
  them, cannot be recovered by an administrator.

## Build and test

Run from the repository root with Foundry and Solidity `0.8.26` available:

```sh
forge build
FOUNDRY_FUZZ_SEED=0x8e695b9a145e118d92cf3e32c8c7520defa3614f0321a4a0b9dfcc15fabfaf23 forge test
forge fmt --check
```

[`foundry.toml`](foundry.toml) pins Solidity `0.8.26`, the Cancun EVM target,
optimizer runs `200`, and `bytecode_hash = "none"`. It enables neither FFI nor
filesystem permissions. Dependencies are ordinary vendored files under `lib/`;
there are no submodules, package installation steps, RPC requirements, or
environment-variable reads in the tests. With the pinned compiler installed,
building and testing need no network.

The test suite includes:

- Metadata, exact initial supply, one mint event, direct deployment and CREATE2
  factory deployment, with the initial recipient distinguished from the factory's
  caller.
- Transfers, zero and self-transfers, events, full-balance movements, contract
  recipients, finite and unlimited approvals, replacement and revocation.
- Insufficient balances and allowances, invalid addresses, unauthorized spending,
  failed-operation rollback, absent mint/burn/admin entry points, and ETH rejection.
- Factory distribution and claim transfer accounting, including transfers to and
  from an ordinary address representing pool settlement. This is a token movement
  simulation, not a Uniswap pool initialization or swap integration test.
- Six fuzz tests, each with 512 cases, and two stateful invariants checked across
  128 sequences of 64 calls. A separate model tracks balances and allowances through
  mixed `transfer`, `approve`, and `transferFrom` operations, while checking that
  all balances sum to the fixed supply.

The supplied protected checks were reviewed as acceptance definitions. They
depend on the verifier's launch harness, environment, and Uniswap contracts not
included in this assignment; they are not claimed as locally executed. The
delivered tests are self-contained and remain usable after `.imd/reads` is removed.

## Deployment and operational responsibilities

The deployable contract is `src/Seal.sol:Seal`; its build artifact is
`out/Seal.sol/Seal.json`. Use its creation bytecode with no appended constructor
arguments, no linked libraries, no ETH value, and no initialization call. Do not
deploy a test fixture or a proxy. Deploying via an intermediary gives that
intermediary the entire supply, so the launch must deploy directly from the
intended factory.

The token itself makes no launch allocations. The launch factory is responsible
for sending 10% to its Merkle distributor, using 80% for pool seeding, and
forwarding the remaining 10% under the supplied launch economics. The full supply
remains at the factory until it performs those transfers. Pool creation, pricing,
liquidity, distribution claims, and the launch manifest belong to the launch
system; there is no `launch.json` or transaction-broadcast script in this project.

Before release, the launch operator should verify the deployed bytecode against
the pinned build, the metadata, the total supply, and the factory's initial
balance; complete the launch system's protected checks and independent security
review; then verify source on the explorer. This assignment performs local
verification only and sends no chain transactions.

### After launch

There are no owner settings, privileged roles, or maintenance calls. Holders
control their balances and authorize spenders themselves. Integrations must use
18 decimal places, check ERC-20 call results, and query current allowances.
Users are responsible for recipient correctness and spender trust. When replacing
a nonzero allowance, revoke it first and wait for confirmation before granting a
new allowance; this limits the standard ERC-20 allowance replacement race.

## Dependencies and review scope

The production dependency is the unmodified ERC-20 import closure from
OpenZeppelin Contracts **v5.0.2**, commit
`dbb6104ce834628e473d2173bbc9d47f81a9eec3`. Tests use forge-std **v1.9.7**, commit
`77041d2ce690e692d6e03cc812b57d1ddaa4d505`. Source URLs, exact commits, and SHA-256
checksums for every vendored file are recorded in
[`lib/dependencies.json`](lib/dependencies.json). Upstream licenses accompany each
dependency. No runtime dependency fetches are required.

The local design review applied the supplied eth-security reference to supply
arithmetic, authorization, input validation, failure atomicity, event behavior,
and external interactions. The only mint call is in the constructor; the runtime
exposes the standard ERC-20 methods and `INITIAL_SUPPLY`. Neither the constructor
nor transfer paths call external contracts. Oracle, signature, randomness, proxy,
and callback mechanisms are absent. Local tests and this design review are not
an independent security audit. Slither and Mythril were not run here.

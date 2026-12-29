# Seal test coverage

The suite tests the deployed `src/Seal.sol` through its public interface. Expected
supply is independently fixed at `1_000_000_000 * 10 ** 18`. No test changes token
storage, mocks token calls, or imports the temporary assignment inputs.

| File | Coverage |
| --- | --- |
| `Seal.t.sol` | Existing deployment, metadata, mint event, ERC-20 operations and errors, absent admin functions, and factory distribution tests; address fuzzing now includes self-transfers without discarded inputs. |
| `Seal.properties.t.sol` | Allowance boundaries, revocation and regrant, non-transitive authorization, contract callers versus transaction origin, atomic two-transfer rollback, round trips, and cumulative spending. |
| `Seal.invariant.t.sol` | Four actors and an independent balance/allowance model driven by 11 actions, including expected failures. Three invariants check conservation, the complete model, and fixed metadata. |
| `helpers/SealFactoryHarness.sol` | Existing CREATE2 factory fixture. |

## Property selection

The supplied Pashov fizz discovery guides were applied as five review passes;
the Trail of Bits property guide informed input bounds and non-vacuity checks.
The properties below follow from the requested fixed-supply token and its ERC-20
interface; no vault, share-conversion, or reward-system assumptions are imposed.

| Review pass | Property and implementation basis | Checks |
| --- | --- | --- |
| Conservation | The constructor mints exactly once (`src/Seal.sol:14`); runtime transfers only redistribute balances (`ERC20.sol:188`). | Tracked balances sum to the independently specified supply after every handler action; the deployer, handler, token, and zero address remain empty in this closed model. |
| State transitions | Transfers and approvals change only their authorized entries (`ERC20.sol:109`, `:132`, `:154`, `:305`). | Every actor balance and owner/spender allowance matches the model; failed transfers cannot consume allowances; replacing or revoking approval changes the effective spending limit. |
| Round trips | Transfers have no fees or unit conversions (`ERC20.sol:188`). | A transfer and its reverse restore both balances exactly, including at zero, one wei, and full supply. Intermediate balances are checked so two silent no-ops cannot pass. |
| Adversarial sequences | Spending requires both funds and the immediate caller's allowance (`ERC20.sol:154`, `:305`; `Context.sol:17`). | Overspending and revoked spending fail; returned funds do not replenish allowance; approval cannot be chained through another holder; transaction origin confers no spending authority. Full balances remain movable after arbitrary preceding actions. |
| Token properties | ERC-20 events and finite/unlimited allowances (`ERC20.sol:215`, `:284`, `:305`). | Success events are checked in the handler; self-transfers preserve balances while delegated self-transfers consume finite allowance; `uint256.max - 1` is finite, while `uint256.max` remains unlimited. |

The handler updates ghost balances and allowances only after successful calls.
Rejected calls use exact custom-error expectations and leave that model untouched.
Setup approvals preceding a rejection are represented in the model. Invariants
then check every modeled balance and allowance, including unrelated actors, so a
failure that corrupts a different entry is also detectable.

The random target list includes ordinary transfer, approval, and delegated
transfer; approval followed by a guaranteed nonzero spend; full-balance transfer;
round trip; over-balance direct and delegated transfers; over-allowance transfer;
revocation followed by attempted spending; and invalid-address operations.
Amounts and actor indices are bounded without `vm.assume`. A deterministic handler
test also exercises every action and all three invalid-address branches, checking
the model after rejected operations.

## Running and results

```sh
forge build
FOUNDRY_FUZZ_SEED=0x8e695b9a145e118d92cf3e32c8c7520defa3614f0321a4a0b9dfcc15fabfaf23 forge test
```

To keep generated files inside the disposable test area, append
`--out test/scratch/out --cache-path test/scratch/cache` to both commands.
No network, new dependencies, environment setup, or configuration changes are
needed. Inline settings request 1,000 runs per fuzz test and 256 invariant
sequences of depth 128.

Local validation with Foundry 1.9.0 and the seed above passed: 56 unit/fuzz tests,
one deterministic handler test, and all three invariants. Foundry 1.9.0 groups the
invariants into one test entry, reporting 58 passing entries overall. The invariant
campaign executed 32,768 handler calls across all 11 selectors, with zero
unexpected handler reverts and zero discarded inputs. Expected token reverts were
explicitly checked within the handlers. No implementation defect was reproduced.

## Scope limits

The conditional wallet-gas requirement was reviewed against Seal and its complete
production import closure. There are no `gasleft()` checks, fixed-gas external
calls, or caught calls in any production function, so none needs the supplied
`WalletGas` helper.

The protected custom-token and ownership checks were read as acceptance
definitions. Their Uniswap and launch harness dependencies are not present here;
these local tests do not claim to execute them. The existing distribution test
simulates exact token movements, not a real pool initialization or swap. There
are no application contracts in this project.

# Rust implementation

Run everything from `rust/`. Minimum Rust 1.94; CI also tests stable.

```bash
cargo fmt --check                                        # CI runs this first
cargo clippy --workspace --all-targets -- -D warnings
cargo test -p findchars -p findchars-csv                 # with z3 on PATH
FINDCHARS_Z3=/nonexistent cargo test -p findchars -p findchars-csv
cargo test --release -p findchars -- --ignored           # offsets beyond 4 GiB, needs 5 GiB
cargo bench -p findchars-bench --bench scan --bench csv -- findchars
```

`findchars` has no dependencies and no build script. z3 is an external program,
started only when an engine is built and direct construction does not suffice.

| Module | Role |
|---|---|
| `target` | Targets, identities, validation |
| `plan` | Targets to rounds, classes and gates |
| `solve/` | Direct construction, SMT-LIB script, z3 process, split, **the 256-byte table check** |
| `tables` | Saved tables |
| `automaton` | Rules to one table, and the loop over the matches. Proved: `Vpa/Pushdown.lean` |
| `kernel/mod.rs` | The only scan loop, generic over the `Simd` trait, and `emit_packed`, which writes matches 8 at a time |
| `kernel/{neon,avx2,avx512,portable}.rs` | `Simd` per instruction set |
| `kernel/laws.rs` | Tests the laws of `Simd` on real hardware |

- Stored lane byte = `TargetId::index() + 1`; 0 means no match.
- Changing the scan loop or a backend requires rechecking its Lean proof.
- `spec/smt/` holds golden SMT scripts shared with Java. Rewrite them with
  `UPDATE_GOLDEN=1 cargo test -p findchars --lib`.

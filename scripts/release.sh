#!/usr/bin/env bash
# Releases both languages under one version: crates.io, Maven Central, tag and
# GitHub release. See .claude/skills/release/SKILL.md.
#
#   scripts/release.sh --dry-run 1.0.0-rc.1    builds and packages, changes nothing
#   scripts/release.sh 1.0.0-rc.1
set -euo pipefail
cd "$(dirname "$0")/.."

dry_run=false
if [[ "${1:-}" == --dry-run ]]; then dry_run=true; shift; fi
version=${1:-}
info() { echo "==> $*"; }
fail() { echo "error: $*" >&2; exit 1; }

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || fail "usage: $0 [--dry-run] X.Y.Z[-rc.N]"
git diff --quiet HEAD || fail "commit your changes first"
command -v z3 >/dev/null || fail "z3 is not on the PATH; the tests need it"
grep -q "^## \[$version\]" CHANGELOG.md || $dry_run || fail "CHANGELOG.md has no section [$version]"
if ! $dry_run; then
  [[ $(git branch --show-current) == main ]] || fail "release from main"
  git fetch -q origin main
  [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] || fail "main differs from origin/main"
  ! git rev-parse -q --verify "refs/tags/v$version" >/dev/null || fail "tag v$version exists"
  [[ -n "${CARGO_REGISTRY_TOKEN:-}" || -f "${CARGO_HOME:-$HOME/.cargo}/credentials.toml" ]] || fail "run 'cargo login' first"
  grep -q '<id>central</id>' "$HOME/.m2/settings.xml" 2>/dev/null || fail "~/.m2/settings.xml has no server 'central'"
  gpg --list-secret-keys 2>/dev/null | grep -q sec || fail "no GPG key to sign the Java artifacts"
  gh auth status >/dev/null 2>&1 || fail "run 'gh auth login' first"
fi

manifests=(rust/Cargo.toml rust/Cargo.lock java/pom.xml java/*/pom.xml)
committed=false
restore() { $committed || git checkout -q -- "${manifests[@]}"; }
trap restore EXIT

info "Version $version"
sed -i.bak -E "s/^version = \"[^\"]*\"/version = \"$version\"/; s/(path = \"[^\"]*\", version = )\"[^\"]*\"/\1\"$version\"/" rust/Cargo.toml
rm rust/Cargo.toml.bak
(cd rust && cargo update -q --workspace)
(cd java && ./mvnw -q versions:set -DnewVersion="$version" -DgenerateBackupPoms=false -DprocessAllModules=true)

# Everything that can fail without publishing runs before anything is published.
info "Testing and packaging"
(cd rust && cargo test -q -p findchars -p findchars-csv && cargo publish --dry-run --allow-dirty -p findchars -p findchars-csv)
sign=(); if $dry_run; then sign=(-Dgpg.skip=true); fi
(cd java && ./mvnw -q clean verify -Prelease ${sign[@]+"${sign[@]}"} -pl libfindchars,libfindchars-csv -am)

if $dry_run; then info "Dry run complete; nothing was published or changed"; exit 0; fi

git add "${manifests[@]}"
git diff --cached --quiet || git commit -m "release: $version"
committed=true

info "Publishing to crates.io, which cannot be undone"
(cd rust && cargo publish -p findchars -p findchars-csv)
info "Publishing to Maven Central"
(cd java && ./mvnw deploy -Prelease -DskipTests -pl libfindchars,libfindchars-csv -am)

git tag -a "v$version" -m "Release $version"
git push origin main "v$version"
notes=(); if [[ "$version" == *-rc.* ]]; then notes=(--prerelease); fi
gh release create "v$version" --title "v$version" --generate-notes ${notes[@]+"${notes[@]}"}
info "Released $version. Now update the pages that say how to install it."

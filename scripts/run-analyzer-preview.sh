#!/usr/bin/env bash
# run-analyzer-preview.sh — Run pulumi preview with the finfocus analyzer policy pack.
#
# This script sets up the correct environment for running the finfocus analyzer
# locally. The analyzer integrates as a Pulumi policy pack and produces cost
# diagnostics inline with pulumi preview output.
#
# The script isolates the demo to use only the aws-public pricing plugin by
# setting FINFOCUS_HOME to a demo-specific directory (~/.finfocus/demo) that
# symlinks only the newest installed aws-public. This avoids recorder plugin
# noise in demo output.
#
# Prerequisites:
#   - finfocus v0.5.4+ binary (make build in finfocus repo)
#   - aws-public plugin installed (finfocus plugin install aws-public)
#   - pulumi CLI on PATH
#   - AWS credentials configured
#
# Usage:
#   cd finfocus-demo
#   ./scripts/run-analyzer-preview.sh
#
# Environment variables:
#   FINFOCUS_BIN              Path to finfocus binary (default: auto-detect from PATH)
#   PULUMI_CONFIG_PASSPHRASE  Pulumi stack passphrase (default: empty string)
#   FINFOCUS_LOG_LEVEL        Log verbosity: debug, info, warn, error (default: warn)

set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

POLICY_PACK_DIR="${HOME}/.finfocus/analyzer"
POLICY_YAML="${POLICY_PACK_DIR}/PulumiPolicy.yaml"
# Pulumi before 3.269 launches pulumi-analyzer-policy-finfocus for the 'finfocus'
# policy runtime; 3.269+ launches the language host pulumi-language-finfocus
# (pulumi/pulumi#24784). Mirrors setupAnalyzerMode in finfocus-action.
POLICY_PACK_ENTRIES=(pulumi-analyzer-policy-finfocus pulumi-language-finfocus)
LANGUAGE_HOST_MIN_VERSION="0.5.4"

# Demo-specific FINFOCUS_HOME — contains only the aws-public plugin (no recorder).
# This keeps demo output clean by preventing the recorder plugin from loading.
DEMO_HOME="${HOME}/.finfocus/demo"
GLOBAL_PLUGINS_DIR="${HOME}/.finfocus/plugins"

PULUMI_CONFIG_PASSPHRASE="${PULUMI_CONFIG_PASSPHRASE:-}"
FINFOCUS_LOG_LEVEL="${FINFOCUS_LOG_LEVEL:-warn}"

# ---------------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------------

die() {
  echo "ERROR: $*" >&2
  exit 1
}

info() {
  echo "==> $*"
}

# version_at_least HAVE WANT: true when dotted version HAVE >= WANT.
# Compares numerically, without sort -V, which some sort builds lack.
version_at_least() {
  local h1 h2 h3 w1 w2 w3
  IFS=. read -r h1 h2 h3 <<< "$1"
  IFS=. read -r w1 w2 w3 <<< "$2"
  if (( h1 != w1 )); then (( h1 > w1 )); return; fi
  if (( h2 != w2 )); then (( h2 > w2 )); return; fi
  (( h3 >= w3 ))
}

# ---------------------------------------------------------------------------
# Locate finfocus binary
# ---------------------------------------------------------------------------

if [[ -n "${FINFOCUS_BIN:-}" ]]; then
  FINFOCUS="${FINFOCUS_BIN}"
elif command -v finfocus &>/dev/null; then
  FINFOCUS="$(command -v finfocus)"
else
  die "finfocus binary not found. Set FINFOCUS_BIN or add finfocus to PATH."
fi

info "Using finfocus: ${FINFOCUS}"

FINFOCUS_VERSION="$("${FINFOCUS}" --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 || true)"
[[ -n "${FINFOCUS_VERSION}" ]] || die "Could not read the version from '${FINFOCUS} --version'."
if ! version_at_least "${FINFOCUS_VERSION}" "${LANGUAGE_HOST_MIN_VERSION}"; then
  die "finfocus ${FINFOCUS_VERSION} cannot run as pulumi-language-finfocus; v${LANGUAGE_HOST_MIN_VERSION}+ is required."
fi
info "finfocus version: ${FINFOCUS_VERSION}"

# ---------------------------------------------------------------------------
# Set up policy pack directory
# ---------------------------------------------------------------------------

if [[ ! -d "${POLICY_PACK_DIR}" ]]; then
  info "Creating policy pack directory: ${POLICY_PACK_DIR}"
  mkdir -p "${POLICY_PACK_DIR}"
fi

info "Writing PulumiPolicy.yaml (version ${FINFOCUS_VERSION})"
printf 'runtime: finfocus\nname: finfocus\nversion: %s\n' "${FINFOCUS_VERSION}" > "${POLICY_YAML}"

# Always sync the binary to ensure we're using the current build. Remove each
# entry first: cp writes through an existing symlink (finfocus analyzer install
# and the finfocus integration tests create them).
for entry in "${POLICY_PACK_ENTRIES[@]}"; do
  info "Syncing ${entry} from: ${FINFOCUS}"
  rm -f "${POLICY_PACK_DIR}/${entry}"
  cp "${FINFOCUS}" "${POLICY_PACK_DIR}/${entry}"
  chmod +x "${POLICY_PACK_DIR}/${entry}"
done

# ---------------------------------------------------------------------------
# Set up demo-specific FINFOCUS_HOME (aws-public only, no recorder)
#
# finfocus loads every plugin found in $FINFOCUS_HOME/plugins/. The recorder
# plugin matches all providers ("*") and injects noise into demo output.
# By pointing FINFOCUS_HOME at a directory that symlinks only aws-public,
# we get clean cost-only output.
# ---------------------------------------------------------------------------

AWS_PUBLIC_SRC="${GLOBAL_PLUGINS_DIR}/aws-public"
[[ -d "${AWS_PUBLIC_SRC}" ]] \
  || die "aws-public plugin not found at ${AWS_PUBLIC_SRC}. Run: finfocus plugin install aws-public"

# Print installed aws-public version dirs, releases before prereleases, so the
# stable sort below ranks v0.3.0 above v0.3.0-rc.1 as semver does.
list_aws_public_versions() {
  local version_dir name
  local prereleases=()
  for version_dir in "${AWS_PUBLIC_SRC}"/*/; do
    [[ -d "${version_dir}" ]] || continue
    name="$(basename "${version_dir}")"
    if [[ "${name}" == *-* ]]; then
      prereleases+=("${name}")
    else
      echo "${name}"
    fi
  done
  if (( ${#prereleases[@]} > 0 )); then
    printf '%s\n' "${prereleases[@]}"
  fi
}

# Like the finfocus registry, use the highest vX.Y.Z dir that holds a plugin
# binary.
AWS_PUBLIC_VERSION=""
while IFS= read -r candidate; do
  for plugin_binary in "${AWS_PUBLIC_SRC}/${candidate}"/finfocus-plugin-*; do
    if [[ -f "${plugin_binary}" ]]; then
      AWS_PUBLIC_VERSION="${candidate}"
      break 2
    fi
  done
done < <(list_aws_public_versions | sort -s -t. -k1.2,1nr -k2,2nr -k3,3nr)
[[ -n "${AWS_PUBLIC_VERSION}" ]] \
  || die "No aws-public version with a plugin binary under ${AWS_PUBLIC_SRC}. Run: finfocus plugin install aws-public"

# Rebuild the demo plugin dir on every run so versions removed from the global
# plugin dir do not linger as dangling symlinks.
#
# NOTE: The finfocus registry uses os.ReadDir + DirEntry.IsDir() to discover
# plugins. In Go, DirEntry.IsDir() returns false for directory-level symlinks
# (it reads the symlink type, not the target). Creating a top-level symlink
# from aws-public → ~/.finfocus/plugins/aws-public would cause the registry
# to skip it. Instead, we create real directories and symlink only the files
# inside so the directory walk works correctly.
info "Setting up aws-public plugin (${AWS_PUBLIC_VERSION}) in demo home: ${DEMO_HOME}"
rm -rf "${DEMO_HOME}/plugins/aws-public"
dest_dir="${DEMO_HOME}/plugins/aws-public/${AWS_PUBLIC_VERSION}"
mkdir -p "${dest_dir}"

# Symlink binary and metadata; skip docs (README, LICENSE, CHANGELOG)
for src_file in "${AWS_PUBLIC_SRC}/${AWS_PUBLIC_VERSION}"/finfocus-plugin-* \
  "${AWS_PUBLIC_SRC}/${AWS_PUBLIC_VERSION}/plugin.metadata.json"; do
  [[ -f "${src_file}" ]] || continue
  ln -s "${src_file}" "${dest_dir}/$(basename "${src_file}")"
done

# ---------------------------------------------------------------------------
# Preflight checks
# ---------------------------------------------------------------------------

if ! command -v pulumi &>/dev/null; then
  die "pulumi CLI not found on PATH."
fi

if [[ ! -f "${PROJECT_DIR}/Pulumi.yaml" ]]; then
  die "No Pulumi.yaml found in ${PROJECT_DIR}. Run from within the finfocus-demo project."
fi

# ---------------------------------------------------------------------------
# Run pulumi preview with the finfocus analyzer
#
# Key requirements:
#   1. --policy-pack points to the directory containing PulumiPolicy.yaml
#   2. The policy pack directory must be in PATH so Pulumi can find
#      'pulumi-analyzer-policy-finfocus' / 'pulumi-language-finfocus' by name
#      (Pulumi looks up the binary by runtime name, not directory contents).
# ---------------------------------------------------------------------------

info "Running pulumi preview with finfocus analyzer..."
info "Policy pack: ${POLICY_PACK_DIR}"
info "Log level:   ${FINFOCUS_LOG_LEVEL}"
info "FINFOCUS_HOME: ${DEMO_HOME} (aws-public only)"
echo ""

export FINFOCUS_LOG_LEVEL
export PULUMI_CONFIG_PASSPHRASE
export FINFOCUS_HOME="${DEMO_HOME}"

# PATH must include the policy pack dir so Pulumi can find the policy pack entries
exec env PATH="${POLICY_PACK_DIR}:${PATH}" \
  pulumi preview \
    --policy-pack "${POLICY_PACK_DIR}" \
    --cwd "${PROJECT_DIR}" \
    "$@"

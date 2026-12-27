# FinFocus Demo - Agent Guidelines

## Purpose

This repository demonstrates the `finfocus-action` GitHub Action for Pulumi
cost estimation. It serves as both a demo and a testing ground for the action.

## Related Repositories

- **finfocus-action**: `../finfocus-action` - The GitHub Action itself
- **finfocus**: `../finfocus` - The CLI tool that performs cost analysis
- **finfocus-plugin-aws-public**: `../finfocus-plugin-aws-public` - AWS
  pricing plugin
- **finfocus-plugin-azure-public**: `../finfocus-plugin-azure-public` - Azure
  pricing plugin

## Workflow Overview

The cost estimation workflow (`cost-estimate.yml`) does the following:

1. Checkout code
2. Configure AWS credentials via OIDC
3. Install Pulumi CLI
4. Log in to Pulumi Cloud via OIDC (`pulumi/auth-actions`) and select the
   deployed `dev` stack, then get a short-lived, read-only Azure login
5. Run `pulumi preview --json` against that stack to generate plan
6. Run `finfocus-action` which:
   - Downloads and installs `finfocus` CLI
   - Installs plugins (e.g., `aws-public` and `azure-public`)
   - Runs cost analysis on the plan JSON
   - Posts a comment to the PR

## Troubleshooting CI Failures

### Key Principle: Never Suppress Errors

**NEVER use `|| true` to suppress errors in workflows.** This repository
exists to test the finfocus-action, so we need to see actual errors. If a step
fails, let it fail visibly.

### Common Failure Points

1. **Pulumi Preview Fails**
   - Check AWS OIDC credentials are configured
   - Check the Azure login step. The Azure provider needs credentials even for a
     preview
   - A failed Pulumi Cloud login means the `PULUMI_ORG` secret is missing or
     the Pulumi Cloud OIDC issuer policy does not allow the run's subject
     (`repo:rshade/finfocus-demo:pull_request` or `...:ref:refs/heads/main`).
     Fork PRs get no OIDC token at all
   - Verify `Pulumi.yaml` is valid
   - Check that required Pulumi plugins are available

2. **finfocus Installation Fails**
   - Check GitHub API rate limits
   - Verify the release assets exist at `rshade/finfocus/releases`
   - Expected asset format: `finfocus-v{version}-{platform}-{arch}.tar.gz`
   - `finfocus-version: latest` resolves to the newest stable `v*` CLI release

3. **Plugin Installation Fails**
   - Check the plugin is listed by `finfocus plugin list --available`
   - Verify plugin releases exist at the plugin's repo
   - For `aws-public`, assets include region suffix: `finfocus-plugin-aws-public_{version}_Linux_x86_64_us-east-1.tar.gz`

4. **Cost Analysis Fails**
   - Ensure `plan.json` contains valid JSON (not error messages)
   - Check that the plan file is not empty
   - Verify the plugin was installed successfully

5. **Analyzer Mode Preview Fails with `no language plugin 'pulumi-language-finfocus'`**
   - Pulumi 3.269.0+ launches a policy pack through `pulumi-language-finfocus`
     and no longer falls back to `pulumi-analyzer-policy-finfocus`
     (pulumi/pulumi#24784)
   - finfocus-action v2.1.1+ (finfocus-action#166) installs that entry, and
     only for finfocus v0.5.4+: an older finfocus fails when launched under
     that name, even on Pulumi 3.268.0. `scripts/run-analyzer-preview.sh`
     installs both entries and stops on a finfocus older than v0.5.4
   - Renovate bumps `pulumi-version` in `analyzer-mode.yml`. #14 and #15 were
     merged with the analyzer check red, which broke the weekly run until
     v2.1.1; don't merge a bump while that check is red
   - Reproduce without AWS: an empty Pulumi YAML project on a local backend,
     plus a policy pack dir holding `PulumiPolicy.yaml` (`runtime: finfocus`)
     and the finfocus binary under both entry names, then
     `pulumi preview --policy-pack <dir>`

### Debugging Tips

1. The finfocus-action now includes extensive logging. Look for:
   - `=== Environment Diagnostics ===` - Shows runtime environment
   - `=== Action Inputs (raw) ===` - Shows what inputs were received
   - `=== Installer: ===` - Shows download/install progress
   - `=== PluginManager: ===` - Shows plugin installation
   - `=== Analyzer: ===` - Shows cost analysis execution

2. To get more details, enable GitHub Actions debug logging:
   - Set repository secret `ACTIONS_STEP_DEBUG` to `true`

3. Check the plan.json content in logs - it should start with `{` and be valid JSON

### Updating the finfocus-action

After making changes to `finfocus-action`:

1. Rebuild the dist: `cd ../finfocus-action && npm run build`
2. `dist/` is committed on `main`; release-please cuts releases and moves the
   `v3` / `v3.x` / `v3.x.y` tags
3. `cost-estimate.yml` and `budget-guardrail.yml` pin an exact release, which
   Renovate bumps; `analyzer-mode.yml` tracks the major tag (`@v3`)

### Breaking Changes

- **v3.0.0** requires finfocus v0.5.0 or later: the install step rejects
  v0.4.x, pinned or cached. Scoring uses only the `scorer` plugin; replace
  `jev` with `scorer` in `install-plugins` and rename `TYPESAFE_API_KEY` to
  `SCORER_API_KEY` (finfocus-action#167)
- **v2.0.0** removed the budget health and scoped-budget inputs
  (`budget-alert-threshold`, `fail-on-budget-health`, `show-budget-forecast`,
  `budget-scopes`, `fail-on-budget-scope-breach`) and their outputs. Use
  `budget-amount` / `budget-currency` / `budget-period` / `budget-alerts`
  instead; the action writes them to `cost.budgets` in
  `~/.finfocus/config.hujson`

### finfocus Config Files

finfocus v0.5.x reads `config.hujson`. In `$FINFOCUS_HOME` a `config.yaml` is
legacy: finfocus converts it to `config.hujson` once, then ignores it.

Because this repo has a `Pulumi.yaml`, finfocus also reads `.finfocus/` in the
repo as a project overlay (`config.hujson`, or `config.yaml` when that is the
only file). An overlay replaces whole top-level sections (`cost`, `plugins`,
`scoring`, ...) of the config the action writes. The committed
`.finfocus/config.hujson` holds only `routing`, which the action doesn't write.
Don't add other sections to it.
`installed_plugins` is not an overlay key; finfocus finds plugins by scanning
`$FINFOCUS_HOME/plugins/`.

### Testing Locally

You can manually test finfocus:

```bash
# Install finfocus
VERSION="$(gh release view --repo rshade/finfocus --json tagName -q .tagName)"
VERSION="${VERSION#v}"
BASE=https://github.com/rshade/finfocus/releases/download
curl -sL "$BASE/v$VERSION/finfocus-v$VERSION-linux-amd64.tar.gz" | tar xz

# Install one pricing plugin per cloud
./finfocus plugin install aws-public
./finfocus plugin install azure-public

# Generate Pulumi plan
pulumi preview --json > plan.json

# Run cost analysis
./finfocus cost projected --pulumi-json plan.json --output json
```

## Public Repository

This repository and its workflow logs are public. Never write account IDs,
login details or the names of private login environments in files, pull
requests or comments.

## Files

- `Pulumi.yaml` - Pulumi program defining AWS and Azure infrastructure
- `Pulumi.dev.yaml` - Stack configuration for dev environment
- `.github/workflows/cost-estimate.yml` - CI workflow for cost estimation
- `.github/workflows/analyzer-mode.yml` - CI workflow for analyzer mode testing
- `.github/workflows/budget-guardrail.yml` - CI check that fails when a change
  goes over the budget
- `.finfocus/config.hujson` - Which plugin answers which kind of cost request
- `scripts/run-analyzer-preview.sh` - Local `pulumi preview` with the finfocus
  analyzer, using only the newest installed `aws-public` plugin
- `scripts/verify-tag-enrichment.sh` - Local E2E check of tag enrichment
  against the deployed `dev` stack

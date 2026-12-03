# FinFocus Demo

[![Cost Estimate](https://github.com/rshade/finfocus-demo/actions/workflows/cost-estimate.yml/badge.svg?event=schedule)](https://github.com/rshade/finfocus-demo/actions/workflows/cost-estimate.yml)
[![Analyzer Mode Demo](https://github.com/rshade/finfocus-demo/actions/workflows/analyzer-mode.yml/badge.svg?event=schedule)](https://github.com/rshade/finfocus-demo/actions/workflows/analyzer-mode.yml)
[![Budget Guardrail](https://github.com/rshade/finfocus-demo/actions/workflows/budget-guardrail.yml/badge.svg?event=schedule)](https://github.com/rshade/finfocus-demo/actions/workflows/budget-guardrail.yml)

Live demo of [finfocus-action](https://github.com/rshade/finfocus-action), a
GitHub Action that estimates cloud costs for Pulumi changes and posts them on
the pull request. It runs [finfocus](https://github.com/rshade/finfocus) with
public AWS and Azure pricing, so the workflows need no billing access. The
deployed stack also has a real AWS bill, which the `aws-ce` plugin reads.

## See It in Action

**[Pull request #1](https://github.com/rshade/finfocus-demo/pull/1)** is the
demo. It stays open on purpose and will never merge: every push to it runs
the workflows against real AWS APIs, so it doubles as the end-to-end test for
finfocus-action.

On that PR you will find:

- A **Cloud Cost Estimate** comment from finfocus-action: monthly cost, budget
  status, top resources, optimization recommendations (for example `t2` to
  `t3` and Graviton migrations), each with risk and worth-acting scores, a
  what-if estimate, and sustainability metrics
- A **Pulumi preview** comment from analyzer mode, with cost diagnostics
  inline next to each resource
- The workflow logs under **Checks**
- A **Budget Guardrail** check that is red on this pull request on purpose

## Feature Gallery

The Budget Guardrail check on PR #1 is red on purpose: the resources that pull
request changes cost more than the $105 monthly budget. The same check passes on
`main`.

| Feature | Where to see it |
| :--- | :--- |
| Cost estimate comment | [Cloud Cost Estimate on PR #1][pr1] |
| Budget status | [Cloud Cost Estimate on PR #1][pr1] |
| Optimization recommendations | [Cloud Cost Estimate on PR #1][pr1] |
| Recommendation scores | [Cloud Cost Estimate on PR #1][pr1] |
| What-if estimate | [Cloud Cost Estimate on PR #1][pr1] |
| Analyzer mode | [Pulumi preview on PR #1][pr1] |
| Budget guardrail | [Fails on PR #1][checks], [passes on main][guard] |
| Dismissed recommendation | [Cost Estimate job summary][cost-runs] |
| Released and unreleased side by side | [PR #1 comments][pr1] |
| Two clouds in one estimate | [One Stack, Two Clouds](#one-stack-two-clouds) |
| Real AWS bill | [Compare with the AWS Bill](#compare-with-the-aws-bill) |

[pr1]: https://github.com/rshade/finfocus-demo/pull/1
[checks]: https://github.com/rshade/finfocus-demo/pull/1/checks
[guard]: https://github.com/rshade/finfocus-demo/actions/workflows/budget-guardrail.yml?query=branch%3Amain
[cost-runs]: https://github.com/rshade/finfocus-demo/actions/workflows/cost-estimate.yml

## How the Demo Is Set Up

`main` holds a small baseline Pulumi YAML program in AWS `us-east-1`:

- VPC, subnet and security group
- 20 GB gp3 EBS volume and a `t3.micro` EC2 instance
- A legacy 8 GB gp2 EBS volume and a legacy `t2.micro` EC2 instance

The legacy resources give finfocus something to recommend: gp2 to gp3 and
`t2` to `t3`. The `t3.micro` adds a Graviton recommendation.

More resources cover cases that the baseline can't show:

| Resource | What it covers |
| :--- | :--- |
| `demo-db` (Postgres, `db.t4g.micro`) | A database and its support dates |
| `demo-alb` (internal load balancer) | Hourly plus usage pricing |
| `demo-ip` (idle Elastic IP) | A public IPv4 charge |
| `shared-name` (instance and volume) | Two resources with one logical name |
| `stopped-instance` | An instance that bills only its root disk |
| `west-instance` | A second region, `us-west-2` |
| `demo-bucket` (S3) | Storage billed by use: a $0 estimate, a real bill |
| `demo-file` (S3 object) | A resource that finfocus lists as unpriced |

At list price the whole stack costs about $73 a month: about $65 on AWS and $8 on
Azure. The Azure part is the VM at $6.13 and its disk at about $1.54, which
`azure-public` doesn't add to the estimate. Keep the stack under $100. A NAT
gateway (about $33) or a database on extended support (about $146 in fees) uses
up most of that or goes over it.

PR #1 changes it the way a real infrastructure PR would. It resizes the legacy
instance to a `t2.large` and adds a `t3.large` instance, which give finfocus a
larger change to price.

### One Stack, Two Clouds

The same Pulumi program also has Azure resources in `northcentralus`:

| Resource | What it covers |
| :--- | :--- |
| `azure-vm` (`Standard_B2pts_v2`) | A second cloud, priced by a second plugin |
| `azure-legacy-scale-set` (`Standard_B1ls`, no instances) | A VM series that Azure retires on 2028-11-15 |
| Resource group, network, subnet and network interface | Azure resources with no direct charge |

finfocus itself holds no cloud prices. It reads the Pulumi preview, sends each
resource to the plugin for its cloud, and combines the answers into one total,
one budget and one list of recommendations:

```text
pulumi preview ──> finfocus ──┬──> aws-public    (AWS list prices)
                              ├──> azure-public  (Azure list prices)
                              └──> aws-ce        (AWS bill, actual cost only)
```

The scale set has no instances, so it costs nothing, but finfocus still warns
about its VM series.

### The Deployed Stack

`main` is deployed as the `dev` stack in Pulumi Cloud and stays up, so billing
sources such as AWS Cost Explorer and CloudZero have real spend on these
resources to report. The workflows only run `pulumi preview` against that
stack, so a pull request's cost comment shows its change against what is
actually deployed. No workflow runs `pulumi up`: the deployed stack changes only
when someone deploys `main` outside CI.

To deploy, sign in to AWS and run `az login` first. The Azure login that the
workflows use is read-only, so it can't deploy.

### Compare with the AWS Bill

[`.finfocus/config.hujson`](.finfocus/config.hujson) takes list prices from
`aws-public` and actual cost from `aws-ce`. With AWS credentials that allow
`ce:GetCostAndUsageWithResources` and `ce:GetDimensionValues`:

```bash
finfocus plugin install aws-public
finfocus plugin install aws-ce
finfocus cost actual --stack dev --from YYYY-MM-DD
```

Use a `--from` date within the last 14 days, because AWS keeps per-resource cost
for that long. AWS charges $0.01 for each Cost Explorer request. The cost
estimate workflow installs `aws-ce` but doesn't ask for actual cost, so it
makes no such request.

The bucket needs data before it costs anything you can see. After deploying the
stack, run this once with AWS credentials that allow `s3:PutObject`,
`s3:GetObject` and `s3:ListBucket` on the bucket:

```bash
scripts/fill-demo-bucket.sh
```

It stores 10 GiB, about $0.23 a month, by uploading 128 MiB and copying it inside
S3. Allow about 48 hours for the cost to appear. It is under a cent a day, so use
a `--from` date several days back. Per-resource cost must be turned on for S3 in
the AWS Cost Management preferences.

## Workflows

- **[`cost-estimate.yml`](.github/workflows/cost-estimate.yml)** (standard
  mode) runs `pulumi preview --json` and hands the plan to finfocus-action,
  which posts the cost comment
- **[`analyzer-mode.yml`](.github/workflows/analyzer-mode.yml)** (analyzer
  mode) installs finfocus as a Pulumi policy pack, so costs appear in the
  `pulumi preview` output
- **[`budget-guardrail.yml`](.github/workflows/budget-guardrail.yml)** fails
  when the resources a change touches cost $105 a month or more. It has one job,
  uses only the released action, and posts no comment. It passes on `main`, which
  changes nothing, and fails on PR #1 (about $129) on purpose. The budget status
  in the cost comment is different: it counts the whole stack

Each workflow runs:

- **On pull requests** to `main`, which is how PR #1 gets its cost and
  preview comments
- **Weekly on a schedule** (Mondays 13:00 UTC) as a health check. The badges
  above show that scheduled run on `main`
- **On demand** from the Actions tab (`workflow_dispatch`)

A red Cost Estimate or Analyzer Mode badge means the demo itself is broken:
a broken AWS or Azure login, a deleted secret, or a bad action release. Budget
Guardrail passes on the scheduled `main` run, so a red guardrail badge means
that run is broken. The check on PR #1 is red on purpose.

`cost-estimate.yml` and `analyzer-mode.yml` each run two jobs:

- **`release`** uses the released action: an exact release tag in standard
  mode and the `@v3` major tag in analyzer mode. This is what users get, and
  it owns the Cloud Cost Estimate comment
- **`action-main`** uses `rshade/finfocus-action@main` as an early warning for
  unreleased changes. It is allowed to fail without failing the run. In
  standard mode it posts a second Cloud Cost Estimate comment, labeled
  `action-main`, so the PR shows the released and unreleased action side by
  side

## Run It in Your Own Repository

The workflows need an AWS role they can assume through GitHub OIDC and an Azure
login. Both only need read access, because `pulumi preview` creates nothing. They
also log in to Pulumi Cloud, as described in [Notes](#notes).

### Step 1: Create the AWS OIDC Identity Provider

1. Go to **IAM Console → Identity providers → Add provider**
2. Select **OpenID Connect**
3. Provider URL: `https://token.actions.githubusercontent.com`
4. Audience: `sts.amazonaws.com`
5. Click **Add provider**

### Step 2: Create the IAM Role

Create an IAM role with this trust policy (replace the account ID and repo):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::YOUR_ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:YOUR_ORG/YOUR_REPO:*"
        }
      }
    }
  ]
}
```

Attach a read-only EC2 policy such as `AmazonEC2ReadOnlyAccess`.

### Step 3: Choose Whether to Keep Azure

The Azure resources need a read-only Azure login of your own. To run the demo on
AWS only:

1. Remove the `azure-` resources and the `azure-native:location` setting from
   `Pulumi.yaml`
2. Remove the **Log in to Azure** step, the `azure-native` plugin and
   `azure-public` from the three workflows

### Step 4: Add the GitHub Secrets

Add these secrets under **Settings → Secrets and variables → Actions**:

| Secret | Value |
| :--- | :--- |
| `AWS_ROLE_ARN` | `arn:aws:iam::YOUR_ACCOUNT_ID:role/YOUR_ROLE_NAME` |
| `PULUMI_ORG` | Your Pulumi Cloud organization |
| `AZURE_LOGIN_ENVIRONMENT` | The environment that provides the Azure login, if you keep Azure |
| `SCORER_API_KEY` (optional) | An API key from the TypeSafe console |

Without the scorer key, the workflow still passes and recommendations show no
scores.

### Step 5: Open a Pull Request

1. Push this repository's contents to `main` of your repository
2. On a branch, change something in `Pulumi.yaml`, for example
   `instanceType: t3.micro` to `instanceType: t3.large`
3. Open a pull request to `main` and wait for the cost comment

## Debugging

The cost estimate workflow sets `debug: "true"` on the action. For
runner-level logs as well, set the `ACTIONS_STEP_DEBUG` secret to `true`.

## Notes

- The workflows log in to Pulumi Cloud with OIDC
  ([`pulumi/auth-actions`](https://github.com/pulumi/auth-actions)), so no
  Pulumi token is stored. They need a `PULUMI_ORG` repository secret and a
  Pulumi Cloud OIDC issuer policy that grants a token to the subjects
  `repo:rshade/finfocus-demo:ref:refs/heads/main` (scheduled and manual runs)
  and `repo:rshade/finfocus-demo:pull_request`
- Analyzer mode on Pulumi 3.269.0 and later needs finfocus-action v2.1.1 or
  later and finfocus v0.5.4 or later, which install the
  `pulumi-language-finfocus` language host
  ([finfocus-action#166](https://github.com/rshade/finfocus-action/pull/166))
- AWS and Azure logins are short-lived and use OIDC, so no static keys are
  stored
- The `aws-public` and `azure-public` plugins use public list prices, and
  `aws-ce` reads the AWS bill
- Scores rank recommendations for review and never dismiss one. Scoring sends
  recommendation data, with resource identifiers pseudonymized, to
  [TypeSafe](https://typesafe.ai/)
- Deploying the stack also needs permission to create RDS instances, load
  balancers, Secrets Manager secrets, and S3 buckets
- Local helper scripts for finfocus development (`run-analyzer-preview.sh`,
  `verify-tag-enrichment.sh`) live on the
  [PR #1 branch](https://github.com/rshade/finfocus-demo/tree/test-cost-chang/scripts)

## Testing Tag Enrichment

The `scripts/verify-tag-enrichment.sh` script runs a comprehensive E2E
verification that finfocus correctly enriches actual cost requests with
`provider`, `resource_type`, `sku`, and `region` metadata.

### Prerequisites

- **finfocus binary** built (`make build` in the finfocus repo)
- **aws-public plugin** installed (`finfocus plugin install aws-public`)
- **recorder plugin** installed (`make install-recorder` in the finfocus repo)
- **Pulumi Cloud login** with access to the deployed `dev` stack, which the
  script reads with `finfocus cost actual` and `pulumi stack export`
- **pulumi CLI** on PATH
- **jq** installed

### Running

```bash
cd finfocus-demo
./scripts/verify-tag-enrichment.sh
```

Override the finfocus binary path if needed:

```bash
FINFOCUS_BIN=/path/to/finfocus ./scripts/verify-tag-enrichment.sh
```

### What It Tests

The script runs 11 test sections organized into four parts:

**Part A -- Output-level verification via aws-public (real pricing):**

| Test | What it checks |
| --- | --- |
| 1 | `resourceType` populated for every resource in JSON output |
| 2 | `adapter` field identifies pricing source (aws-public vs estimate) |
| 3 | `resourceType` values use Pulumi type token format |
| 4 | EC2/EBS resources return non-zero costs from real pricing |
| 5 | Consistency: all aws: prefix, USD currency, valid date ranges |

**Part B -- Proto-level verification via recorder (request inspection):**

| Test | What it checks |
| --- | --- |
| 6 | Enriched tags in gRPC request: provider, resource_type, sku, region |
| 7 | User-defined tags (e.g. Name) preserved alongside enriched tags |
| 8 | SKU values match the instance and volume types in the `dev` stack state |

**Part C -- Data quality checks on aws-public output:**

| Test | What it checks |
| --- | --- |
| 9 | Breakdown field contains pricing details for priced resources |
| 10 | Cost period sanity: dailyCosts length, date ordering, costPeriod |

**Part D -- Projected cost (informational):**

| Test | What it checks |
| --- | --- |
| 11 | Projected cost output (expected empty when no pending changes) |

### Expected Output

```text
ALL TESTS PASSED: N/N
```

The assertion count depends on how many resources the `dev` stack holds.

The script exits 0 on success, non-zero with the failure count on failure.
Test 11 (projected cost) is informational -- it reports INFO rather than
FAIL when the stack has no pending changes.

### Implementation Details

- The recorder pass runs with `FINFOCUS_CACHE_TTL=0`, so the cache is off
  and every request reaches the recorder
- Test 8 takes its expected SKUs from `pulumi stack export`, not from
  `Pulumi.yaml`: this branch defines instances that are never deployed
- Temporary output is written to `test_output/` and cleaned up on exit
- The recorder pass uses `--adapter recorder` with mock responses enabled

## Links

- [finfocus-action](https://github.com/rshade/finfocus-action)
- [finfocus](https://github.com/rshade/finfocus)
- [finfocus-plugin-aws-public](https://github.com/rshade/finfocus-plugin-aws-public)
- [finfocus-plugin-azure-public](https://github.com/rshade/finfocus-plugin-azure-public)

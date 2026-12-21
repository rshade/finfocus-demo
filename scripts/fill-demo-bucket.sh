#!/usr/bin/env bash
# Stores 10 GiB in demo-bucket, about $0.23 a month, so its storage shows up
# on the AWS bill. Uploads one 128 MiB object, then copies it 79 times inside
# S3. Safe to run again: it overwrites the same keys.
#
# Usage: scripts/fill-demo-bucket.sh [stack]   (default: dev)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

stack="${1:-dev}"
object_mib=128
object_count=80

bucket="$(pulumi stack output bucketName --stack "$stack")"
AWS_REGION="$(pulumi config get aws:region --stack "$stack")"
export AWS_REGION

echo "Uploading the first ${object_mib} MiB object to ${bucket}"
head -c "$((object_mib * 1024 * 1024))" /dev/zero |
  aws s3 cp - "s3://${bucket}/filler/000" --only-show-errors

echo "Copying it $((object_count - 1)) times inside S3"
seq -f '%03g' 1 "$((object_count - 1))" |
  xargs -P 8 -I{} aws s3api copy-object \
    --bucket "$bucket" --key "filler/{}" \
    --copy-source "${bucket}/filler/000" --output text --query 'CopyObjectResult.ETag' >/dev/null

aws s3 ls "s3://${bucket}/filler/" --summarize --human-readable | tail -2

#!/usr/bin/env bash
# Reuse the owning orchestration's staging, graceful shutdown and cold backup.
set -euo pipefail

if (($# != 4)) || [[ -z $1 || -z $2 || -z $3 || -z $4 ]]; then
	printf 'usage: deploy-release.sh HOST DIR REPO TAG\n' >&2
	exit 2
fi
host=$1 dir=$2 repo=$3 tag=$4
orchestrator=$(dirname -- "${BASH_SOURCE[0]}")/../../../scripts/kube.sh
if [[ ! -f $orchestrator || -L $orchestrator ]]; then
	printf 'error: safe deployment requires the workspace root scripts/kube.sh; no files changed\n' >&2
	printf 'Use the owning workspace: SHELFMD_KUBE_DATA_ROOT=DIR TFGM_RELEASE_TAG=TAG just kube deploy HOST tfgm\n' >&2
	exit 2
fi
# Preserve explicit selection and transport settings. The root requires HOST,
# stages before shutdown, verifies a cold backup and installs before applying
# Kubernetes resources; none of these operations is a globally atomic rollout.
export SHELFMD_KUBE_DATA_ROOT=$dir TFGM_REPO=$repo TFGM_RELEASE_TAG=$tag
if [[ -n ${TFGM_SSH_IDENTITY_FILE:-} ]]; then export SHELFMD_SSH_IDENTITY_FILE=$TFGM_SSH_IDENTITY_FILE; fi
if [[ -n ${TFGM_SSH_CONFIG:-} ]]; then export SHELFMD_SSH_CONFIG=$TFGM_SSH_CONFIG; fi
if [[ -n ${TFGM_BACKUPS:-} ]]; then export SHELFMD_KUBE_BACKUPS=$TFGM_BACKUPS; fi
exec bash "$orchestrator" deploy "$host" tfgm

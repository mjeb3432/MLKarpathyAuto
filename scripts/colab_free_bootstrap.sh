#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/mjeb3432/MLKarpathyAuto.git}"
BRANCH="${BRANCH:-colab-free}"
WORKDIR="${WORKDIR:-/content/MLKarpathyAuto}"
RUN_MODE="${RUN_MODE:-smoke}"
AUTORESEARCH_CACHE_DIR="${AUTORESEARCH_CACHE_DIR:-/content/autoresearch-cache}"
AUTORESEARCH_ARTIFACT_DIR="${AUTORESEARCH_ARTIFACT_DIR:-$AUTORESEARCH_CACHE_DIR/artifacts}"
RUN_STAMP="${RUN_STAMP:-$(date -u +%Y%m%dT%H%M%SZ)}"

have_command() {
  command -v "$1" >/dev/null 2>&1
}

require_gpu_runtime() {
  if ! have_command nvidia-smi; then
    echo "No NVIDIA runtime detected." >&2
    echo "In Colab use Runtime > Change runtime type > GPU before re-running." >&2
    exit 1
  fi
  nvidia-smi || true
}

ensure_uv() {
  if have_command uv; then
    return
  fi
  python3 -m pip install -q uv
}

clone_or_update_repo() {
  if [[ ! -d "$WORKDIR/.git" ]]; then
    git clone "$REPO_URL" "$WORKDIR"
  fi

  cd "$WORKDIR"
  git remote set-url origin "$REPO_URL"
  git fetch origin
  git checkout "$BRANCH"
  git pull --ff-only origin "$BRANCH"
}

ensure_results_tsv() {
  if [[ ! -f results.tsv ]]; then
    printf 'commit\tval_bpb\tmemory_gb\tstatus\tdescription\n' > results.tsv
  fi
}

cache_is_prepared() {
  local data_path="$AUTORESEARCH_CACHE_DIR/datasets/tinystories/data/tinystories_gpt4_clean.parquet"
  local tokenizer_dir="$AUTORESEARCH_CACHE_DIR/datasets/tinystories/tokenizer"

  [[ -f "$data_path" ]] \
    && [[ -f "$tokenizer_dir/tokenizer.pkl" ]] \
    && [[ -f "$tokenizer_dir/token_bytes.pt" ]]
}

prepare_if_needed() {
  if cache_is_prepared; then
    echo "TinyStories cache already prepared at $AUTORESEARCH_CACHE_DIR"
    return
  fi

  echo "Preparing TinyStories dataset and tokenizer..."
  AUTORESEARCH_CACHE_DIR="$AUTORESEARCH_CACHE_DIR" uv run prepare.py
}

save_artifacts() {
  local run_dir="$AUTORESEARCH_ARTIFACT_DIR/$RUN_STAMP"
  mkdir -p "$run_dir"

  if [[ -f results.tsv ]]; then
    cp results.tsv "$run_dir/results.tsv"
  fi
  if [[ -f smoke.log ]]; then
    cp smoke.log "$run_dir/smoke.log"
  fi
  if [[ -f run.log ]]; then
    cp run.log "$run_dir/run.log"
  fi

  {
    echo "repo_url=$REPO_URL"
    echo "branch=$BRANCH"
    echo "run_mode=$RUN_MODE"
    echo "workdir=$WORKDIR"
    echo "cache_dir=$AUTORESEARCH_CACHE_DIR"
    echo "git_commit=$(git rev-parse HEAD)"
  } > "$run_dir/run-env.txt"
}

run_training() {
  local status=0
  local log_file=""
  local cmd=(uv run train.py)

  case "$RUN_MODE" in
    prepare-only)
      echo "Prepare-only mode complete."
      return 0
      ;;
    smoke)
      log_file="smoke.log"
      cmd+=(--smoke-test)
      ;;
    baseline)
      log_file="run.log"
      ;;
    *)
      echo "Unsupported RUN_MODE=$RUN_MODE. Use prepare-only, smoke, or baseline." >&2
      exit 1
      ;;
  esac

  echo "Running: ${cmd[*]}"
  set +e
  AUTORESEARCH_CACHE_DIR="$AUTORESEARCH_CACHE_DIR" "${cmd[@]}" > "$log_file" 2>&1
  status=$?
  set -e

  tail -n 80 "$log_file" || true

  if [[ $status -ne 0 ]]; then
    echo "Training exited with status $status" >&2
    return $status
  fi
}

main() {
  local status=0

  require_gpu_runtime
  ensure_uv
  clone_or_update_repo
  ensure_results_tsv
  uv sync
  prepare_if_needed
  set +e
  run_training
  status=$?
  set -e
  save_artifacts

  if [[ $status -ne 0 ]]; then
    exit "$status"
  fi

  echo
  echo "Artifacts saved under: $AUTORESEARCH_ARTIFACT_DIR/$RUN_STAMP"
}

main "$@"

#!/usr/bin/env bash
# Scores two registered packages on the public test files in baseline/fixtures:
#   registration 87, this adapter, and registration 96, the family's Canonical module from 18 to 27 Nov 2026.
# Both are downloaded from the URLs in the node's registry and checked against the registered hashes.
# 96's address stopped serving on 29 Nov 2026; without a copy in baseline/pkg, 87 is scored alone.
# Needs: git, curl, jq, openssl 3.2 or newer (for keccak-256), python 3.10+ with requirements.txt installed.
set -euo pipefail
cd "$(dirname "$0")/.."
NODE=${NODE:-https://devnode.telegraphprotocol.com}
REL=https://github.com/telegraphprotocol/telegraph-foundation/releases/download/modernbert-base-lora16-v1

# 1. Telegraph's kit (package reader) and the Foundation Model that validators run (599 MB)
[ -d kit ] || { git clone -q https://github.com/telegraphprotocol/telegraph-wasm-baseline kit && git -C kit checkout -q 1ed063e; }
mkdir -p kit/foundation
( cd kit/foundation
  for f in foundation_lora_fp32.onnx foundation.json tokenizer.json SHA256SUMS; do [ -s "$f" ] || curl -fL -O "$REL/$f"; done
  sha256sum -c --ignore-missing SHA256SUMS )

# 2. Both packages, from the registry. A copy already in baseline/pkg is used if it matches the registered hash.
mkdir -p baseline/pkg
REG=$(curl -fsS "$NODE/api/wasm?intent=SANCTIONS_SCREENING_MATCH&resolve=SANCTIONS_SCREENING_MATCH_GENERAL")
PKGS=()
for id in 87 96; do
  read -r url hash < <(jq -r --argjson id "$id" '[.. | objects | select(has("registration_id")) | select(.registration_id == $id)][0] | "\(.wasm_url) \(.wasm_hash)"' <<<"$REG")
  f=baseline/pkg/reg$id.safetensors
  have=$( { [ -s "$f" ] && openssl dgst -keccak-256 "$f" | awk '{print $NF}'; } || true )
  if [ "$have" != "$hash" ] && ! curl -fsSL "$url" -o "$f"; then
    rm -f "$f"
    # 96's author removed the repository that served it, and its licence forbids re-hosting it.
    if [ "$id" = 96 ]; then echo "registration 96: $url no longer serves; scoring 87 alone (the README's figures for 96 come from the 20 Nov run in evidence/clean-run-2026-11-20/)"; continue; fi
    echo "registration $id: could not download $url"; exit 1
  fi
  got=$(openssl dgst -keccak-256 "$f" | awk '{print $NF}')
  [ "$got" = "$hash" ] || { rm -f "$f"; echo "registration $id: the file hashes to $got, the registry says $hash"; exit 1; }
  echo "registration $id: $url matches the registered hash $hash"
  PKGS+=(--pkg "reg$id=$f")
done

# 3. Score. A pair is won only when the better answer scores strictly above the worse one, as on the node.
python score_pairs.py --threads "${THREADS:-4}" "${PKGS[@]}" \
  --out baseline/scores.jsonl baseline/fixtures/*.jsonl > baseline/scores.log
python baseline/table.py

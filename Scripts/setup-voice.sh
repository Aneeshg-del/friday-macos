#!/bin/zsh
set -euo pipefail
umask 077
dir="$HOME/Library/Application Support/FridayVoice"
mkdir -p "$dir"
cp "${0:A:h}/kokoro.py" "$dir/"
cd "$dir"
uv venv --python 3.12 --allow-existing
uv pip install kokoro-onnx==0.4.9 onnxruntime==1.32.0 cryptography==46.0.5
base=https://huggingface.co/onnx-community/Kokoro-82M-v1.0-ONNX/resolve/1939ad2a8e416c0acfeecc08a694d14ef25f2231
fetch() {
  if [[ ! -e "$2" ]]; then curl -fsSL "$base/$1" -o "$2.part"; mv "$2.part" "$2"; fi
  echo "$3  $2" | shasum -a 256 -c -
}
fetch onnx/model_quantized.onnx model.onnx fbae9257e1e05ffc727e951ef9b9c98418e6d79f1c9b6b13bd59f5c9028a1478
fetch voices/bf_emma.bin bf_emma.bin 669fe0647f9dd04fcab92f1439a40eeb4c8b4ab1f82e4996fe3d918ce4a63b73
cat > StartVoice.command <<'START'
#!/bin/zsh
cd "${0:A:h}"
exec .venv/bin/python -I kokoro.py --serve
START
chmod 700 StartVoice.command
echo "Run $dir/StartVoice.command to start local speech."

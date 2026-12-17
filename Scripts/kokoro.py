"""Local speech companion. No text or audio logs."""
import sys, time, resource, io, json, wave, os
from pathlib import Path
start = time.perf_counter()
import numpy as np
import onnxruntime as ort
ort.disable_telemetry_events()
from kokoro_onnx.tokenizer import Tokenizer

root = Path(__file__).resolve().parent
config = ort.SessionOptions()
config.intra_op_num_threads = 3
config.add_session_config_entry("session.intra_op.allow_spinning", "0")
providers = ["CPUExecutionProvider"]
if "--coreml" in sys.argv:
    providers.insert(0, ("CoreMLExecutionProvider", {"ModelFormat":"MLProgram","MLComputeUnits":"ALL"}))
session = ort.InferenceSession(str(root/"model.onnx"), config, providers=providers)
tokenizer = Tokenizer()
styles = np.fromfile(root/"bf_emma.bin", dtype=np.float32).reshape(-1,256)

def render(text, pace):
    phones = tokenizer.phonemize(text, "en-gb")
    ids = tokenizer.tokenize(phones)
    if not 0 < len(ids) < len(styles):
        raise ValueError()
    result = session.run(None, {"input_ids":np.asarray([[0,*ids,0]],np.int64),
        "style":styles[len(ids):len(ids)+1],"speed":np.array([pace],np.float32)})[0]
    samples = np.clip(result.flatten()*32767,-32767,32767).astype("<i2")
    # Preserve a short breath while trimming model padding.
    audible = np.flatnonzero(np.abs(samples.astype(np.int32)) > 90)
    if not len(audible):
        raise ValueError()
    samples = samples[max(0,int(audible[0])-1200):int(audible[-1])+3000]
    buf = io.BytesIO()
    with wave.open(buf,"wb") as f:
        f.setparams((1,2,24000,0,"NONE","NONE"))
        f.writeframes(samples.tobytes())
    return buf.getvalue()

if "--benchmark" in sys.argv:
    print(session.get_providers(),[(i.name,i.type) for i in session.get_inputs()],flush=True)
    for i in range(4):
        cpu = time.process_time()
        audio = render("Good morning. I've checked the schedule and there's time for coffee.",0.98)
        print("ms",round(1000*(time.perf_counter()-start)),"cpu ms",round(1000*(time.process_time()-cpu)),
              "peak MiB",resource.getrusage(resource.RUSAGE_SELF).ru_maxrss//1048576,"bytes",len(audio),flush=True)
        start = time.perf_counter()
elif "--serve" in sys.argv:
    from http.server import HTTPServer, BaseHTTPRequestHandler
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    from cryptography.hazmat.primitives.hashes import SHA256

    os.umask(0o077)
    private = root/".identity"
    if not private.exists():
        with private.open("xb") as f:
            f.write(X25519PrivateKey.generate().private_bytes_raw())
    identity = X25519PrivateKey.from_private_bytes(private.read_bytes())
    (root/"FridayVoice.pub").write_bytes(identity.public_key().public_bytes_raw())

    class Speech(BaseHTTPRequestHandler):
        timeout = 4

        def log_message(self, *args):
            pass

        def do_POST(self):
            try:
                size = int(self.headers["Content-Length"])
                if self.path != "/voice" or not 60 <= size <= 4096 or "Origin" in self.headers:
                    raise ValueError()
                data = self.rfile.read(size)
                shared = identity.exchange(X25519PublicKey.from_public_bytes(data[:32]))
                key = HKDF(SHA256(),32,b"FridayVoice",b"v1").derive(shared)
                aes = AESGCM(key)
                text, pace = json.loads(aes.decrypt(data[32:44],data[44:],b"text"))
                if not 0 < len(text) <= 320 or not 0.5 <= pace <= 2:
                    raise ValueError()
                audio = render(text,pace)
                nonce = os.urandom(12)
                body = nonce + aes.encrypt(nonce,audio,b"audio")
            except Exception:
                self.send_error(400)
                return
            self.send_response(200)
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except OSError:
                pass

    with HTTPServer(("127.0.0.1",18746),Speech) as server:
        print("Voice ready. Pair FridayVoice.pub in Voice Studio. Press Control-C to stop.",flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass

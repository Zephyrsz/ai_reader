"""Prepare cn0202 iOS resources using pj_espnet_train's FP32 exporter."""
import argparse
import hashlib
import json
import shutil
import sys
import tempfile
from importlib.metadata import distribution
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("training_repo", type=Path)
parser.add_argument("snapshot", type=Path)
args = parser.parse_args()
sys.path.insert(0, str(args.training_repo.resolve()))

import torch
from espnet2.bin.tts_inference import Text2Speech
from espnet2.text.phoneme_tokenizer import pypinyin_g2p_phone
from pypinyin.constants import PHRASES_DICT, PINYIN_DICT
from checkpoint_tools.inference_weights import load_weights
from checkpoint_tools.registry import verify_manifest
from portable_tts.export_onnx import export_graphs, graphs

source = json.loads((args.snapshot / "manifest.json").read_text())
verify_manifest(args.snapshot, source)
if source["id"] != "cn0202-600000-infer-fp32":
    raise ValueError("Expected cn0202-600000-infer-fp32")
torch.set_num_threads(2)
tts = Text2Speech(train_config=args.snapshot / "config.yaml", device="cpu")
load_weights(tts.model, args.snapshot)
generator = tts.model.tts.generator
tokens = (args.snapshot / "tokens.txt").read_text().splitlines()
if (tts.train_args.g2p != "pypinyin_g2p_phone" or tts.train_args.token_list != tokens
        or len(tokens) != 190 or tts.fs != 22050 or generator.upsample_factor != 256
        or generator.text_encoder.attention_dim != 192):
    raise ValueError("Unexpected model contract")

destination = Path(__file__).resolve().parents[1] / "NativeAssets/ESPnet"
destination.parent.mkdir(exist_ok=True)
if destination.exists():
    raise FileExistsError(destination)
with tempfile.TemporaryDirectory(dir=destination.parent) as staging:
    output = Path(staging) / "ESPnet"
    output.mkdir()
    shutil.copyfile(args.snapshot / "tokens.txt", output / "tokens.txt")
    export_graphs(output / "graph", *graphs(tts))
    notices = output / "notices"
    notices.mkdir()
    pypinyin = distribution("pypinyin")
    license_file = next(path for path in pypinyin.files if path.name == "LICENSE.txt")
    shutil.copyfile(pypinyin.locate_file(license_file), notices / "pypinyin-LICENSE.txt")
    runtime_notices = destination.parent / "Voicevox/notices"
    for notice in runtime_notices.glob("ONNX-Runtime-*.txt"):
        shutil.copyfile(notice, notices / notice.name)
    vocabulary = {token: index for index, token in enumerate(tokens)}
    def ids(text):
        return [vocabulary.get(phone, 1) for phone in pypinyin_g2p_phone(text)]

    characters = {chr(code): ids(chr(code)) for code in PINYIN_DICT}
    phrases = {}
    for phrase in PHRASES_DICT:
        phones = ids(phrase)
        if phones != [phone for char in phrase for phone in characters.get(char, [1])]:
            phrases[phrase] = phones
    (output / "phones.json").write_text(json.dumps({"characters": characters, "phrases": phrases},
                                                  ensure_ascii=False, separators=(",", ":")))
    files = {p.relative_to(output).as_posix(): hashlib.file_digest(p.open("rb"), "sha256").hexdigest()
             for p in output.rglob("*") if p.is_file()}
    (output / "manifest.json").write_text(json.dumps({"model": source["id"], "files": files}, indent=2))
    output.rename(destination)

"""Converts the openWakeWord models in Resources/WakeWordONNX to Core ML (Resources/WakeWord) and writes the reference outputs
that Tests/RedOSCoreTests/WakeWordCoreMLTests.swift compares against.

    uv venv -p 3.12 .venv-wakeword
    uv pip install -p .venv-wakeword -r scripts/wakeword-requirements.txt
    .venv-wakeword/bin/python -I scripts/convert-wakeword.py [--check-only]

Each model is converted with fixed input shapes (the ones RedOSWakeWord uses), float32 precision, through
onnx2torch and a traced TorchScript module. The script fails when Core ML and ONNX Runtime disagree by more than
TOLERANCE on random inputs or on the test recordings, so a bad conversion never reaches the repository.
"""

import argparse
import json
import shutil
import sys
import wave
from pathlib import Path

import coremltools as ct
import numpy as np
import onnx
import onnxruntime as ort
import torch
from onnx2torch import convert

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Resources" / "WakeWordONNX"
MODELS = ROOT / "Resources" / "WakeWord"
FIXTURES = ROOT / "Tests" / "RedOSCoreTests" / "Fixtures" / "WakeWord"

CHUNK, CONTEXT = 1280, 480
MEL_FRAMES, MEL_BINS = 76, 32
EMBEDDINGS, EMBEDDING_SIZE = 16, 96
TOLERANCE = {"melspectrogram": 1e-3, "embedding_model": 1e-3, "hey_red": 1e-4}

SHAPES = {
    "melspectrogram": (1, CHUNK + CONTEXT),
    "embedding_model": (1, MEL_FRAMES, MEL_BINS, 1),
    "hey_red": (1, EMBEDDINGS, EMBEDDING_SIZE),
}


def onnx_session(name):
    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    return ort.InferenceSession(str(SOURCES / f"{name}.onnx"), options, providers=["CPUExecutionProvider"])


def run_onnx(session, values):
    return session.run(None, {session.get_inputs()[0].name: values.astype(np.float32)})[0]


def run_coreml(model, values):
    return next(iter(model.predict({"input": values.astype(np.float32)}).values()))


def traceable(graph):
    """Rewrites a few ONNX ops into equivalent ones that onnx2torch and Core ML handle.
    onnx2torch only takes Clip bounds that are constants. melspectrogram clips at max - 80 dB (top_db), a
    computed scalar, Core ML cannot broadcast a scalar Max/Min from a traced module: Clip(x, low, high)
    becomes low + Relu(x - low), then high - Relu(high - y), Max(a, b) becomes a + Relu(b - a) and x ** 2 becomes x * x; the same
    functions up to float rounding (checked below against ONNX Runtime)."""
    constants = {initializer.name for initializer in graph.graph.initializer}
    values = {initializer.name: onnx.numpy_helper.to_array(initializer) for initializer in graph.graph.initializer}
    for node in graph.graph.node:
        if node.op_type == "Constant" and node.attribute and node.attribute[0].type == onnx.AttributeProto.TENSOR:
            values[node.output[0]] = onnx.numpy_helper.to_array(node.attribute[0].t)
    make = onnx.helper.make_node
    nodes = []
    for node in graph.graph.node:
        exponent = values.get(node.input[1]) if node.op_type == "Pow" else None
        if exponent is not None and exponent.size == 1 and float(exponent.reshape(-1)[0]) == 2.0:
            # Core ML's pow is NaN for negative bases even with exponent 2 (the STFT's real and imaginary parts).
            nodes.append(make("Mul", [node.input[0], node.input[0]], [node.output[0]]))
            continue
        if node.op_type == "Max" and len(node.input) == 2:
            # Max(a, b) = a + Relu(b - a): embedding_model's Max against a broadcast constant.
            a, b = node.input
            out = node.output[0]
            nodes += [make("Sub", [b, a], [out + "_gap"]), make("Relu", [out + "_gap"], [out + "_up"]),
                      make("Add", [a, out + "_up"], [out])]
            continue
        if node.op_type != "Clip" or all(name in constants for name in node.input[1:] if name):
            nodes.append(node)
            continue
        value, low, high = (list(node.input) + ["", ""])[:3]
        out = node.output[0]
        if high in values and np.all(np.isinf(values[high])):
            high = ""  # Clip(x, low, +inf): no upper bound (high - Relu(high - y) would be inf - inf)
        if low:
            nodes += [
                make("Sub", [value, low], [out + "_shifted"]),
                make("Relu", [out + "_shifted"], [out + "_above"]),
                make("Add", [out + "_above", low], [out + "_low" if high else out]),
            ]
            value = out + "_low" if high else value
        if high:
            nodes += [
                make("Sub", [high, value], [out + "_room"]),
                make("Relu", [out + "_room"], [out + "_over"]),
                make("Sub", [high, out + "_over"], [out]),
            ]
    del graph.graph.node[:]
    graph.graph.node.extend(nodes)
    onnx.checker.check_model(graph)
    return graph


def convert_model(name):
    graph = traceable(onnx.load(str(SOURCES / f"{name}.onnx")))
    module = convert(graph).eval()
    example = torch.zeros(SHAPES[name])
    with torch.no_grad():
        traced = torch.jit.trace(module, example)
    model = ct.convert(
        traced,
        inputs=[ct.TensorType(name="input", shape=SHAPES[name], dtype=np.float32)],
        outputs=[ct.TensorType(name="output", dtype=np.float32)],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT32,
        minimum_deployment_target=ct.target.macOS14,
    )
    model.short_description = f"openWakeWord {name}, converted from {name}.onnx by scripts/convert-wakeword.py"
    return model


def random_input(name, rng):
    if name == "melspectrogram":
        return rng.uniform(-20000, 20000, SHAPES[name])
    if name == "embedding_model":
        return rng.uniform(0, 4, SHAPES[name])
    return rng.uniform(-3, 3, SHAPES[name])


def check_random(name, session, model):
    rng = np.random.default_rng(7)
    worst = 0.0
    for _ in range(8):
        values = random_input(name, rng)
        expected, actual = run_onnx(session, values), run_coreml(model, values)
        if expected.shape != actual.shape and expected.size != actual.size:
            sys.exit(f"{name}: shapes differ, {expected.shape} vs {actual.shape}")
        difference = np.abs(expected.reshape(-1) - actual.reshape(-1))
        if not np.all(np.isfinite(actual)) or not np.all(np.isfinite(difference)):
            sys.exit(f"{name}: Core ML returned NaN or infinity, conversion rejected")
        worst = max(worst, float(np.max(difference)))
    print(f"{name}: max difference on random inputs {worst:.2e} (tolerance {TOLERANCE[name]:.0e})")
    if worst > TOLERANCE[name]:
        sys.exit(f"{name}: Core ML differs from ONNX Runtime, conversion rejected")


def read_wav(path):
    with wave.open(str(path)) as file:
        if file.getframerate() != 16000 or file.getnchannels() != 1 or file.getsampwidth() != 2:
            sys.exit(f"{path.name}: expected 16 kHz mono 16-bit PCM")
        return np.frombuffer(file.readframes(file.getnframes()), dtype="<i2").astype(np.float32)


def scores(audio, run):
    """The streaming steps of WakeWordDetector.scores: one score per completed 80 ms chunk, from the second
    chunk on (the first has no context before it)."""
    mels = np.ones((MEL_FRAMES, MEL_BINS), dtype=np.float32)
    features, result = [], []
    for end in range(2 * CHUNK, len(audio) + 1, CHUNK):
        window = audio[end - CHUNK - CONTEXT:end].reshape(1, -1)
        mel = run("melspectrogram", window).reshape(-1, MEL_BINS) / 10 + 2
        mels = np.concatenate([mels, mel])[-MEL_FRAMES:]
        features.append(run("embedding_model", mels.reshape(1, MEL_FRAMES, MEL_BINS, 1)).reshape(-1))
        features = features[-EMBEDDINGS:]
        if len(features) == EMBEDDINGS:
            result.append(float(run("hey_red", np.stack(features).reshape(1, EMBEDDINGS, EMBEDDING_SIZE)).reshape(-1)[0]))
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check-only", action="store_true", help="convert and compare, write nothing")
    arguments = parser.parse_args()
    sessions = {name: onnx_session(name) for name in SHAPES}
    models = {}
    for name in SHAPES:
        models[name] = convert_model(name)
        check_random(name, sessions[name], models[name])

    references = {}
    for path in sorted(FIXTURES.glob("*.wav")):
        audio = read_wav(path)
        expected = scores(audio, lambda name, values: run_onnx(sessions[name], values))
        actual = scores(audio, lambda name, values: run_coreml(models[name], values))
        if len(expected) != len(actual) or not np.all(np.isfinite(actual)):
            sys.exit(f"{path.name}: Core ML scores missing or not finite, conversion rejected")
        worst = max((abs(a - b) for a, b in zip(expected, actual)), default=0.0)
        print(f"{path.name}: {len(expected)} scores, best {max(expected, default=0):.4f}, max difference {worst:.2e}")
        if worst > 1e-3:
            sys.exit(f"{path.name}: scores differ between Core ML and ONNX Runtime, conversion rejected")
        references[path.name] = [round(score, 6) for score in expected]

    if arguments.check_only:
        return
    for name, model in models.items():
        target = MODELS / f"{name}.mlpackage"
        if target.exists():
            shutil.rmtree(target)
        model.save(str(target))
    (FIXTURES / "references.json").write_text(json.dumps(references, indent=2, sort_keys=True) + "\n")
    print("written", ", ".join(f"{name}.mlpackage" for name in models), "and references.json")


if __name__ == "__main__":
    main()

"""Convert OpenCV Zoo's SFace (ONNX) to Core ML for FaceLock.

Usage: python convert-sface.py face_recognition_sface_2021dec.onnx SFace.mlpackage
Needs: torch, coremltools, onnx, onnx2torch.
Model input: 112x112 RGB-ordered as BGR planes, 0-255, aligned with the 5-point ArcFace template. Output: 128 floats.
"""
import sys
import numpy as np
import onnx, onnx2torch, torch, coremltools as ct

src, dst = sys.argv[1], sys.argv[2]
model = onnx.load(src)
weights = {t.name for t in model.graph.initializer}
print("inputs:", [(i.name, [d.dim_value for d in i.type.tensor_type.shape.dim]) for i in model.graph.input if i.name not in weights])
net = onnx2torch.convert(model).eval()
example = torch.rand(1, 3, 112, 112) * 255
traced = torch.jit.trace(net, example)
ml = ct.convert(traced, inputs=[ct.TensorType(name="face", shape=(1, 3, 112, 112))],
                outputs=[ct.TensorType(name="embedding")],
                minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT16)
ml.short_description = "SFace face embedding (OpenCV Zoo, Apache-2.0). Input: aligned 112x112 BGR face, 0-255."
ml.save(dst)

# Check the Core ML model agrees with the original network.
x = np.random.rand(1, 3, 112, 112).astype(np.float32) * 255
ref = net(torch.from_numpy(x)).detach().numpy().ravel()
got = np.asarray(ml.predict({"face": x})["embedding"]).ravel()
cos = float(np.dot(ref, got) / np.linalg.norm(ref) / np.linalg.norm(got))
print(f"saved {dst}; output size {got.size}; cosine vs original {cos:.5f}")
assert got.size == 128 and cos > 0.999

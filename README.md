# local-llm-on-old-amd

**You tried ROCm. It probably didn't work. Vulkan does — and it runs on hardware from 2012 forward.**

Run a local LLM + local speech-to-text on old AMD iGPUs that ROCm won't support. Specifically tested on an AMD **Carrizo** APU from 2015 in a 15-year-old HP laptop, but the same recipe works for any AMD GPU with GCN 1st-gen or newer — that's any AMD iGPU or dGPU from roughly 2012 onward (HD 7000 series and later).

**The quick answer:**

- **Will this work on my machine?** If you have an AMD GPU from 2012 or later, almost certainly yes. Check with `vulkaninfo | grep deviceName` — if it prints a GPU name, you're set.
- **How long will this take?** About 30 minutes of build time on slow hardware, plus an `apt install` for Vulkan libraries. No code changes to llama.cpp or whisper.cpp required — both compile cleanly with Vulkan once you pass the flag.

---

## Why Vulkan and not ROCm

AMD's official compute stack, ROCm, dropped support for pre-Vega hardware years ago. If you have a Carrizo, Kaveri, Bristol Ridge, Raven Ridge, Stoney Ridge, Polaris, or any other older card, ROCm will either refuse to install or silently fall back to CPU.

Vulkan is different. It's a graphics-and-compute API that AMD's open-source Mesa driver (`radv`) supports all the way back to GCN 1st-gen (2012). Both llama.cpp and whisper.cpp have mature Vulkan backends that give you most of the GPU speedup ROCm would have, without the compatibility wall.

In practice: on a Carrizo iGPU in 2026, Gemma 4 E2B runs at about 5 tokens/second via Vulkan — not blazing, but conversational. Whisper.cpp STT on the same hardware runs at about 3x real-time. Usable for a personal assistant, absolutely usable for voice.

## The hard-learned lesson (please read before building)

**Do not run Vulkan compute on the same iGPU that's driving your desktop, while you're using the desktop.**

On an integrated GPU, the compositor (what draws your screen) and the LLM compute share the same hardware. When a long inference hits VRAM pressure at the wrong moment, the chip can go into a reset cascade: VRAM loss → compositor dies → black screen → reboot required. This happened to us once at 03:05 in the morning when an automated fallback chain kicked an LLM job onto the iGPU while the desktop was idle.

The fix is structural, not tactical. Two options:

1. **Dedicate a separate machine for inference.** A Ryzen 7 7840U Mini PC is about $500 and solves this cleanly. Recommended if your main machine matters.
2. **Gate the Vulkan LLM to only run when voice is active.** This is the pattern we shipped — see `scripts/start-on-demand.sh` and the "gating" section below. It starts the LLM service when the voice loop opens, stops it on exit. Vulkan and the compositor never share the iGPU at the same time.

Both approaches work. Pick one before you build. Option 2 is what this recipe defaults to.

---

## Prerequisites

- An AMD GPU with GCN 1st-gen or newer (any AMD GPU from ~2012 onward — HD 7000 series and later)
- A Linux desktop with Mesa `radv` drivers installed (default on most distros)
- About 4 GB of RAM free for the LLM + 1 GB for Whisper
- About 10 GB of disk for the model files

### Install Vulkan libraries and build tools

On Ubuntu/Debian:

```bash
sudo apt update
sudo apt install -y \
  build-essential cmake git pkg-config \
  libvulkan-dev mesa-vulkan-drivers vulkan-tools glslang-tools
```

On Fedora:

```bash
sudo dnf install -y \
  gcc gcc-c++ cmake git \
  vulkan-headers vulkan-loader-devel mesa-vulkan-drivers vulkan-tools glslang
```

Check that Vulkan sees your GPU:

```bash
vulkaninfo --summary | grep deviceName
# Should print something like:
# deviceName = AMD Radeon(TM) R7 Graphics (RADV CARRIZO)
```

If nothing shows up, your Mesa install isn't finding the GPU — check `lspci | grep -i vga` to confirm the card is actually AMD, and consult Mesa's driver docs.

---

## Build llama.cpp with Vulkan

```bash
git clone https://github.com/ggml-org/llama.cpp.git
cd llama.cpp
cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON
cmake --build build --config Release -j$(nproc)
```

The binary you want is at `build/bin/llama-server`. On a Carrizo, the build takes about 10-15 minutes.

A one-command version is in [`scripts/build-llama.sh`](scripts/build-llama.sh).

### Download a model

Gemma 4 E2B (instruction-tuned, Q4_K_M quantization) is a good starting point — small enough to fit in Carrizo's memory budget, quality is reasonable:

```bash
mkdir -p ~/models
cd ~/models
# Get the file from Hugging Face (you need a free HF account for Gemma models)
huggingface-cli download google/gemma-4-E2B-it-GGUF gemma-4-E2B-it-Q4_K_M.gguf --local-dir . --local-dir-use-symlinks False
```

### Test it

```bash
~/llama.cpp/build/bin/llama-server \
  -m ~/models/gemma-4-E2B-it-Q4_K_M.gguf \
  -ngl 99 --port 8081 --host 127.0.0.1 \
  -c 8192
```

`-ngl 99` offloads all layers to the GPU. `-c 8192` sets an 8K context window (you can go higher on more RAM — 16K works on Carrizo if you have 14+ GB).

In another terminal:

```bash
curl http://127.0.0.1:8081/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"gemma","messages":[{"role":"user","content":"Hello"}]}'
```

Should get a response in 2-5 seconds. If it comes back instantly with only CPU-load-looking-utilization, the Vulkan backend isn't being used — check the llama-server startup logs for `Vulkan0` being mentioned.

---

## Build whisper.cpp with Vulkan

```bash
git clone https://github.com/ggerganov/whisper.cpp.git
cd whisper.cpp
cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON
cmake --build build --config Release -j$(nproc)
```

### Download a Whisper model

```bash
cd ~/whisper.cpp
bash ./models/download-ggml-model.sh base.en
# Or `small.en` if you have more RAM and want better accuracy
```

### Test it

```bash
~/whisper.cpp/build/bin/whisper-server \
  -m ~/whisper.cpp/models/ggml-base.en.bin \
  --port 8082 --host 127.0.0.1 -l en
```

Performance on a Carrizo iGPU: roughly 3.3× faster than CPU-only. An 11-second audio clip transcribes in 3.5s on Vulkan vs 11.8s on CPU.

---

## The gating pattern (keep Vulkan off your compositor's iGPU when idle)

This is the important part. See [`scripts/start-on-demand.sh`](scripts/start-on-demand.sh) and [`systemd/`](systemd/).

The idea:

1. Install the llama-server systemd user unit, but **don't enable it at boot**.
2. When you want to use the LLM (voice session, chat, whatever), run `start-on-demand.sh`.
3. The script starts the service, waits for health, runs your application, and traps any exit (Ctrl+C, crash, normal end) to stop the service.
4. Vulkan compute on the iGPU only runs when your application is actively using it.

```bash
# Install the unit (don't enable)
cp systemd/llama-gemma4.service ~/.config/systemd/user/
systemctl --user daemon-reload

# Start your session
./scripts/start-on-demand.sh your-voice-or-chat-app

# When your app exits, the service stops automatically
```

The critical line is the `trap`:

```bash
trap 'systemctl --user stop llama-gemma4.service' EXIT INT TERM
```

This ensures the Vulkan process stops even if your app crashes. Without it, a crashed app leaves llama-server running on the iGPU indefinitely, and eventually something else on your desktop will try to use the GPU and you'll be back in the reset-cascade situation.

Whisper is less dangerous because STT runs in short bursts and doesn't hold VRAM like an LLM session does. You can leave the whisper-vulkan service enabled at boot if you want. The llama-server one, don't.

---

## Troubleshooting

- **`vulkaninfo` prints nothing.** Your Mesa install isn't finding the GPU. On older Ubuntu versions, `mesa-vulkan-drivers` might be too old; consider the `ppa:kisak/kisak-mesa` PPA.
- **llama.cpp builds but uses CPU only.** Check the startup log for the line `Vulkan0: AMD Radeon...`. If it's missing, your `GGML_VULKAN=ON` flag didn't take — delete `build/` and rebuild.
- **Kernel crashes on LLM load.** You're sharing the iGPU between compositor and compute. Use the gating pattern above. If it keeps happening, consider a dedicated inference box.
- **Random freezes or amdgpu errors in journalctl.** Some Carrizo-class hardware has stability issues with specific kernel versions. On this machine we pin to `6.17.0-19` because `6.17.0-20` shipped an amdgpu regression. Check `journalctl -k -p err` and cross-reference your kernel version if you see instability that doesn't match the other items above.

---

## What this is not

A driver. A library. A fork of llama.cpp. The actual hard work was done by [Mesa](https://www.mesa3d.org/) (for the `radv` Vulkan driver), the [llama.cpp](https://github.com/ggml-org/llama.cpp) team (for the Vulkan compute backend), and the [whisper.cpp](https://github.com/ggerganov/whisper.cpp) team. This repo is a *reproducible recipe* for running those projects on old AMD hardware that most guides assume is dead.

If the recipe helps you, go thank the upstream projects — they did the real work.

---

## License

MIT. See [LICENSE](LICENSE).

---

*Maintained by [kithfoss](https://github.com/kithfoss). If you find something broken or want to contribute a variant for a different AMD chip, open an issue or PR.*

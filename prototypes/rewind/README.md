# Rewind storage experiment

Run from the repository root on macOS with the Swift toolchain installed.

```sh
swiftc -O prototypes/rewind/Rewind.swift -o /tmp/snapline-rewind-benchmark
/usr/bin/time -l /tmp/snapline-rewind-benchmark
```

This standalone test generates 3840 × 2160 images in memory. It never reads a display, requests permission, saves frames or launches Snapline. It feeds six seconds of synthetic data into a five-second window at 5 Hz. The timestamps are simulated, so the benchmark runs as fast as the machine allows.

Both strategies use lossless LZ4 with a raw fallback. **Frame** compresses each image independently. **Strip** reuses unchanged 128-row bands using dirty regions supplied by the generator. Each frame directly references all its bands, so scrubbing never needs to replay older changes. On a real capture stream, missing or uncertain dirty regions must trigger a full refresh.

## Sample run

Apple M3 Pro, macOS 27.2.1, Swift 6.1.2, optimized build. Each row has 30 appends and 50 scrub requests. Timings exclude fixture generation, pixel verification and presenting a frame on screen.

| Scene | Storage | Frames retained | Peak payload MiB | Encode p95 ms | Scrub p95 ms | Events recovered |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Idle text | Frame | 25 | 21.28 | 4.98 | 3.69 | 20/20 |
| Idle text | Strip | 25 | 3.50 | 1.65 | 3.70 | 20/20 |
| Scrolling text | Frame | 25 | 21.28 | 4.07 | 3.70 | 20/20 |
| Scrolling text | Strip | 25 | 16.19 | 3.32 | 3.74 | 20/20 |
| Full-screen noise | Frame | 8 | 252.85 | 25.54 | 3.09 | 7/20 |
| Full-screen noise | Strip | 8 | 252.84 | 28.35 | 2.87 | 7/20 |

Twenty menu stand-ins appear at seeded random times for 500 ms each on one shared timeline. Recovery means a matching pixel was present in a retained frame during the event. Every retained frame also passed full byte comparison with the source, including the rendered text. The checks cover time expiry across gaps, frozen input rejection, pressure eviction, purge and explicit restart. No encode exceeded 200 ms. Freezing the existing list took under 0.001 ms and releasing its references took under 0.05 ms in this run.

**The 256 MiB budget only covers retained frame payloads.** The entire test process reached 647 MiB resident memory, including synthetic images, staging, compression, decoding, verification and allocator overhead. The six cases together took 3.85 seconds wall time, 2.76 seconds user CPU and 0.91 seconds system CPU. Releasing references does not guarantee immediate OS memory reclamation or secure erasure.

## Decision

Try strip reuse for mostly static screens. Keep the actual time range visible. At high entropy the buffer shortened to eight samples spanning 1.4 seconds, well below the 19/20 recovery goal. Noise deliberately stresses storage and does not model typical video. Test real motion and measure total memory with reusable staging buffers before choosing a shipping codec.

This test cannot establish shortcut-to-visible latency, actual frame drops, GPU use, power consumption or device lifecycle behavior. Those require a separately consented live trial on battery and external power. No background capture is included here.

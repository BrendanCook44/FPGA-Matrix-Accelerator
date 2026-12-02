# FPGA Matrix ML Accelerator

An 8×8 signed int8 matrix-multiply accelerator, written in SystemVerilog for the AMD Artix-7 (Digilent Basys 3). A host PC streams two matrices to the board over UART. The FPGA computes `C = A × B` on a 64-PE output-stationary array of DSP48 slices, with an N-generic accumulator width, and streams the result back. A Python host script checks it against NumPy.

The project was built in stages on the same board: a single-MAC sequential datapath (first with a LUT multiplier, then a DSP48), followed by the 64-PE DSP array. Each build is measured for utilization, timing and compute cycles; see [Results](#results).

> **Status:** UART layer verified on hardware. The 64-PE array is verified in simulation end to end (load, compute, transmit) against an independent golden model, meets timing at 100 MHz, and runs on the Basys 3, matching NumPy on all host tests.

---

## Architecture

```mermaid
flowchart LR
    PC["Host PC<br/>Python + pyserial"] -- "RsRx · 128 B<br/>(A, then B)" --> RX["uart_rx<br/>2-FF sync,<br/>mid-bit sampling"]
    RX -- "data_in<br/>data_valid" --> ACC["matrix_accelerator<br/>FSM + 64-PE DSP array"]
    ACC -- "data_out<br/>tx_start" --> TX["uart_tx"]
    TX -- "tx_ready" --> ACC
    TX -- "RsTx · 192 B<br/>(C)" --> PC
```

`matrix_accelerator_top` connects the three blocks and passes down two parameters: `CLKS_PER_BIT` (default 868) and `N` (default 8). Only the top-level port names (`clk`, `RsRx`, `RsTx`) match the Basys 3 XDC.

### Accelerator FSM

```mermaid
stateDiagram-v2
    [*] --> RECEIVING_DATA
    RECEIVING_DATA --> COMPUTING_MATRIX: 2·N² bytes loaded
    COMPUTING_MATRIX --> TRANSMITTING_MATRIX: N k-steps done
    TRANSMITTING_MATRIX --> RECEIVING_DATA: BYTES_PER_ELEMENT·N² bytes sent
```

| State | Behavior |
|---|---|
| `RECEIVING_DATA` | Each `data_valid` pulse stores `data_in` row-major into A (first N² bytes), then into B (next N²). |
| `COMPUTING_MATRIX` | All N² PEs (one DSP48E1 each) work in parallel. On every clock, PE `[row][column]` adds `A[row][k] · B[k][column]` to its own `C[row][column]`, held in the DSP's P register; on `k == 0` it adds to 0 instead, which starts a fresh sum. Each row of PEs shares `A[row][k]` and each column shares `B[k][column]`, so `k` is the only operand select. N clocks (8) in total. |
| `TRANSMITTING_MATRIX` | Each `C[i][j]` is sent as `BYTES_PER_ELEMENT` bytes (3 for N = 8), LSB first, row-major. A new byte is issued on `tx_ready && !tx_start`. The `!tx_start` guard stops a double send during the one-cycle lag before `tx_ready` drops. |

### Numeric format

- **Inputs:** signed int8 (two's complement).
- **Accumulator / output:** N-generic signed width, `ACCELERATOR_WIDTH = $clog2(128·128·N + 1) + 1`. The worst case is (−128)·(−128)·N; for N = 8 that's 131,072 = 2¹⁷, which needs 19 bits signed.
- **On the wire:** each output element is sign-extended to `BYTES_PER_ELEMENT × 8` bits, where `BYTES_PER_ELEMENT = ceil(ACCELERATOR_WIDTH / 8)` (3 bytes, 24 bits for N = 8), then sent one byte at a time. The host decodes each group with `int.from_bytes(b, "little", signed=True)`.

---

## Host protocol

| Direction | Bytes | Contents |
|---|---|---|
| PC → FPGA | 64 | Matrix A, row-major, int8 |
| PC → FPGA | 64 | Matrix B, row-major, int8 |
| FPGA → PC | 192 | Matrix C, row-major, 3 bytes/element, little-endian, signed |

UART runs at 115200 baud, 8N1. At a 100 MHz clock, `CLKS_PER_BIT = 868` (actual 868.056, an error of 0.0065%).

---

## Performance model

One transaction moves 320 bytes × 10 bits at 115200 baud, about **27.8 ms**. The 64-PE array computes C in N = 8 cycles, **80 ns** at 100 MHz, so the system is roughly **350,000× I/O-bound**. The earlier single-MAC datapath took N³ = 512 cycles (5.1 µs), about 5,000× I/O-bound.

Cutting compute from 512 cycles to 8 doesn't change end-to-end latency over UART. What it shows is the datapath tradeoff, trading DSP slices for cycles, which is what this project measures. Once compute is parallel, data movement is the bottleneck.

---

## Results

### Phase 0: UART echo baseline (on hardware)

The UART layer was brought up first as an echo-plus-one design. It's kept as a known-good fallback bitstream.

| Metric | Value |
|---|---|
| LUT | 64 (0.31%) |
| FF | 63 (0.15%) |
| DSP48E1 | 0 |
| BRAM | 0 |
| WNS / WHS | 5.409 ns / 0.152 ns |
| Fmax equivalent | ~218 MHz |

### Accelerator builds (implementation)

Routed results at a 100 MHz constraint. Raw reports and per-build worst-path breakdowns are in [`reports/`](reports/).

| Build | Compute cycles | LUT | FF | DSP | WNS | Fmax | Failing endpoints |
|---|---|---|---|---|---|---|---|
| Single MAC, LUT multiplier | 512 | 1,276 | 2,355 | 0 | −0.731 ns | 93.2 MHz | 169 |
| Single MAC, DSP multiplier | 512 | 858 | 2,319 | 1 | −0.048 ns | 99.5 MHz | 5 |
| **64-PE DSP array** | **8** | **858** | **1,113** | **64** | **+0.610 ns** | **106.5 MHz** | **0** |

The single-MAC builds miss timing on the same path: the counter fans out to 64:1 operand muxes, through the multiply-add, and the result fans out to all 64 C registers. The array removes both ends of that path. Each PE keeps its result in its own DSP, and the operand select shrinks to an 8:1 mux on `k`. It meets timing with 64× the multipliers and the same LUT count as the single-DSP build. Its worst path is now the broadcast of each operand to 8 DSPs.

### On hardware

The 64-PE array bitstream runs on the Basys 3. The host script (`scripts/matrix_accelerator.py`) sends four test cases over UART and compares each returned C with NumPy `A @ B`. All four match exactly.

| Test | Result | Round trip |
|---|---|---|
| A = −128, B = −128 (largest positive result) | Pass | 28.2 ms |
| A = −128, B = 127 (negative results, sign extension) | Pass | 31.5 ms |
| Numbered A × identity B | Pass | 31.9 ms |
| Random, seed 12345 | Pass | 31.9 ms |

The measured round trip matches the 27.8 ms UART model; the remainder is host-side USB-serial and Python overhead. Compute is 80 ns of it.

---

## Roadmap

Each step targets a limit measured in the current design.

1. **Systolic dataflow.** Pass operands between neighboring PEs through registers instead of broadcasting each one to 8 DSPs. Broadcast routing is 83% of the array's current worst path, and neighbor-to-neighbor links keep every wire short with a fanout of 1.
2. **On-chip weights.** Keep weights resident in block RAM so only inputs and results cross the UART link. Moving operands is now ~350,000× slower than computing on them, so data movement is the bottleneck to attack.
3. **Quantized int8 MLP inference.** Run a small trained int8 neural network end to end on the board, with the host only sending inputs and reading predictions, and compare the outputs against the same quantized network in NumPy.

---

## Repository layout

```
├── vivado/
│   ├── matrix_accelerator.xpr                 Vivado 2025.2 project
│   └── matrix_accelerator.srcs/
│       ├── sources_1/new/
│       │   ├── matrix_accelerator_top.sv      Top level: uart_rx + accelerator + uart_tx
│       │   ├── matrix_accelerator.sv          FSM and 64-PE DSP array datapath
│       │   ├── matrix_accelerator_pkg.sv      state_t / matrix_selection_t enums
│       │   ├── uart_rx.v, uart_tx.v           UART PHY (verified)
│       │   └── uart_echo_top.v, echo_core.v   Phase 0 echo design
│       ├── sim_1/new/*_tb.sv                  SystemVerilog testbenches
│       └── constrs_1/.../Basys-3-Master.xdc   Pin and clock constraints
├── reports/                                   Vivado utilization and timing reports per build
└── scripts/
    └── matrix_accelerator.py                  Host driver (pyserial + NumPy)
```

The UART and echo modules are Verilog. The accelerator and all testbenches are SystemVerilog.

---

## Building and running

**Requirements:** Vivado 2025.2 (XSim), Digilent Basys 3, [uv](https://docs.astral.sh/uv/) for the Python host environment.

**Python environment**

The host script's dependencies are pinned in `pyproject.toml` and `uv.lock`. Any installed Python 3.13 or newer works.

1. Install uv.

   Windows:
   ```
   winget install astral-sh.uv
   ```
   macOS:
   ```
   brew install uv
   ```
   Then restart your terminal so it picks up the new PATH. Alternatives: Astral's [standalone installer](https://docs.astral.sh/uv/getting-started/installation/), or `pip install uv` if you already have Python.
2. From the repo root:
   ```
   uv sync
   ```
   This uses your existing Python (uv downloads one only if no 3.13+ is installed) and creates `.venv/` with the exact locked package versions. `uv run` (below) syncs automatically, so this step is optional.

**Simulation**
1. Open `vivado/matrix_accelerator.xpr`.
2. Set the simulation top (e.g. `matrix_accelerator_tb`).
3. Set `xsim.simulate.runtime` to `all`. The testbenches end with `$finish`.

**Hardware**
1. Set `matrix_accelerator_top` as the synthesis top and generate the bitstream.
2. Program the Basys 3 over USB.
3. Run the host script, passing the board's serial port (default `COM3` on Windows; on macOS use the `/dev/tty.usbserial-*` device that `ls /dev/tty.usbserial-*` lists). It runs four test cases and prints pass/fail and the round-trip time for each.
   ```
   uv run scripts/matrix_accelerator.py COM3
   ```

---

## Hardware

| | |
|---|---|
| Board | Digilent Basys 3 |
| FPGA | AMD Artix-7 `xc7a35tcpg236-1` (20.8k LUT, 41.6k FF, 90 DSP48E1, 50 BRAM) |
| Clock | 100 MHz (pin W5) |
| UART | USB-UART bridge: `RsRx` = B18, `RsTx` = A18 |

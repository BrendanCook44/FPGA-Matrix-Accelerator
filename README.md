# FPGA Matrix ML Accelerator

An 8×8 signed int8 matrix-multiply accelerator, written in SystemVerilog for the AMD Artix-7 (Digilent Basys 3). A host PC streams two matrices to the board over UART. The FPGA computes `C = A × B` with an N-generic accumulator width and streams the result back. A Python host script checks it against NumPy.

The project is being built in stages. A single-MAC sequential datapath is followed by a 64-PE output-stationary DSP48 array, and each stage is measured for utilization, timing and throughput on the same board.

> **Status:** UART layer verified on hardware. Accelerator verified in simulation end to end (load, compute, transmit) against an independent golden model; board bring-up in progress.

---

## Architecture

```mermaid
flowchart LR
    PC["Host PC<br/>Python + pyserial"] -- "RsRx · 128 B<br/>(A, then B)" --> RX["uart_rx<br/>2-FF sync,<br/>mid-bit sampling"]
    RX -- "data_in<br/>data_valid" --> ACC["matrix_accelerator<br/>FSM + datapath"]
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
    COMPUTING_MATRIX --> TRANSMITTING_MATRIX: last C element stored
    TRANSMITTING_MATRIX --> RECEIVING_DATA: BYTES_PER_ELEMENT·N² bytes sent
```

| State | Behavior |
|---|---|
| `RECEIVING_DATA` | Each `data_valid` pulse stores `data_in` row-major into A (first N² bytes), then into B (next N²). |
| `COMPUTING_MATRIX` | Nested `k → j → i` counters drive one multiply-accumulate per clock. When `k == N-1`, `accumulator + product` is written to `C[i][j]` and the accumulator clears. |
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

The single-MAC datapath takes N³ = 512 cycles, about **5.1 µs** at 100 MHz. One transaction moves 320 bytes × 10 bits at 115200 baud, about **27.8 ms**. That makes the system roughly **5,000× I/O-bound**. The UART link, not compute, limits end-to-end throughput.

The planned DSP array cuts compute from 512 cycles to 8. That won't change end-to-end latency over UART, but it shows the datapath tradeoff (DSP and LUT cost vs. cycles), which is the main thing this project measures. Measured numbers will go in [Results](#results).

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

### Single-MAC accelerator

*Pending board bring-up:* utilization, WNS/fmax and measured transfer vs. compute time. Implementation reports for each build are in [`reports/`](reports/).

### 64-PE DSP array

*Planned.*

---

## Repository layout

```
├── vivado/
│   ├── matrix_accelerator.xpr                 Vivado 2025.2 project
│   └── matrix_accelerator.srcs/
│       ├── sources_1/new/
│       │   ├── matrix_accelerator_top.sv      Top level: uart_rx + accelerator + uart_tx
│       │   ├── matrix_accelerator.sv          FSM and MAC datapath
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
3. Run the host script. The serial port is set in `open_serial_port()` and defaults to `COM3` (Windows). On macOS, change it to the board's `/dev/tty.usbserial-*` device (`ls /dev/tty.usbserial-*` lists it).
   ```
   uv run scripts/matrix_accelerator.py
   ```

---

## Hardware

| | |
|---|---|
| Board | Digilent Basys 3 |
| FPGA | AMD Artix-7 `xc7a35tcpg236-1` (20.8k LUT, 41.6k FF, 90 DSP48E1, 50 BRAM) |
| Clock | 100 MHz (pin W5) |
| UART | USB-UART bridge: `RsRx` = B18, `RsTx` = A18 |

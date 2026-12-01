# Implementation reports

Vivado 2025.2 implementation results for each build of the accelerator, on the Basys 3 (`xc7a35tcpg236-1`) with a 100 MHz clock constraint (10 ns period). Each folder holds the raw reports exported from the routed design. This page summarizes them.

| Folder | Build |
|---|---|
| [`01_sequential_mac_lut_multiplier/`](01_sequential_mac_lut_multiplier/) | Single-MAC datapath, default synthesis (Vivado built the 8×8 multiplier from LUTs and carry chains) |

Each folder contains:

| File | Command | Contents |
|---|---|---|
| `utilization.rpt` | `report_utilization` | LUT, FF, mux, BRAM, DSP and IO counts |
| `utilization_hier.rpt` | `report_utilization -hierarchical` | The same counts per module instance |
| `timing_summary.rpt` | `report_timing_summary -max_paths 10` | WNS/TNS/WHS, failing endpoints, constraint checks |
| `worst_paths.rpt` | `report_timing -max_paths 10 -path_type full -input_pins` | Cell-by-cell delay of the 10 worst setup paths |

---

## Single-MAC, LUT multiplier

### Utilization (routed)

| Resource | Used | Available | Util % |
|---|---|---|---|
| Slice LUTs | 1,276 | 20,800 | 6.13 |
| Slice registers (FF) | 2,355 | 41,600 | 5.66 |
| F7 muxes | 297 | 16,300 | 1.82 |
| F8 muxes | 108 | 8,150 | 1.33 |
| Slices | 945 | 8,150 | 11.60 |
| DSP48E1 | 0 | 90 | 0.00 |
| Block RAM tiles | 0 | 50 | 0.00 |
| Bonded IOB | 3 | 106 | 2.83 |

`matrix_accelerator` accounts for 1,222 LUTs and 2,301 FFs; the UART modules make up the rest. The FF count is dominated by the matrices, which are held in registers: A and B are 2 × 64 × 8 = 1,024 bits, and C is 64 × 19 = 1,216 bits.

### Timing (routed)

| Metric | Value |
|---|---|
| WNS (setup) | −0.731 ns |
| TNS | −40.093 ns |
| Failing setup endpoints | 169 of 4,717 |
| WHS (hold) | 0.168 ns, 0 failing |
| Achievable clock | 1 / 10.731 ns ≈ 93.2 MHz |

Timing is not met at 100 MHz. The worst path runs from a replicated copy of the row counter, `i_reg[1]_rep__2`, to `matrix_c_reg[1][7][17]/D`. Its data path delay is 10.553 ns across 13 logic levels (6 CARRY4, 6 LUT, 1 MUXF7), split 4.492 ns logic and 6.061 ns routing (57% routing).

Breakdown of the worst path by stage:

| Stage | Delay (ns) | Notes |
|---|---|---|
| Counter register clock-to-out and fanout | 1.591 | `i_reg` copy drives 116 loads |
| Operand read mux (LUT6 + MUXF7) | 1.740 | Mux output drives 39 loads |
| Multiply and accumulate (LUTs + carry chains) | 5.623 | No DSP; 6 CARRY4 stages |
| Result to the C registers | 1.599 | Sum bit drives 60 loads through the write-select LUT |
| **Total** | **10.553** | |

`check_timing` reports one input and one output port with no I/O delay. Those are `RsRx` and `RsTx`, which are asynchronous UART lines (the receiver has its own two-flop synchronizer), so no I/O delay constraint applies to them.

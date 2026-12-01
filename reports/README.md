# Implementation reports

Vivado 2025.2 implementation results for each build of the accelerator, on the Basys 3 (`xc7a35tcpg236-1`) with a 100 MHz clock constraint (10 ns period). All numbers are from the routed design.

## Comparison

| Build | LUT | FF | DSP | BRAM | WNS | Fmax | Failing endpoints | Worst path |
|---|---|---|---|---|---|---|---|---|
| [01 LUT multiplier](01_sequential_mac_lut_multiplier/) | 1,276 | 2,355 | 0 | 0 | −0.731 ns | 93.2 MHz | 169 / 4,717 | `i` counter → operand mux → LUT multiply-add → `matrix_c` |
| 02 DSP multiplier | — | — | — | — | — | — | — | *Pending* |

Fmax is 1 / (10 ns − WNS).

## Builds

### 01 Sequential MAC, LUT multiplier

The single-MAC datapath with default synthesis settings. Vivado built the 8×8 multiplier from LUTs and carry chains rather than a DSP48 slice. The matrices are held in flip-flops (A and B: 1,024 bits; C: 1,216 bits), which accounts for most of the FF count. The 297 F7 and 108 F8 muxes are the 64:1 operand read muxes.

Timing is not met at 100 MHz. The worst path is 10.553 ns over 13 logic levels, and 57% of it is routing:

| Stage | Delay (ns) |
|---|---|
| Counter register clock-to-out, fanout to 116 loads | 1.591 |
| Operand read mux (LUT6 + MUXF7) | 1.740 |
| Multiply and accumulate (LUTs + 6 CARRY4) | 5.623 |
| Sum bit fanout to 60 `matrix_c` registers | 1.599 |

### 02 Sequential MAC, DSP multiplier

*Pending.* The same datapath with `(* use_dsp = "yes" *)` on the product signal.

## Report files

Each build folder contains four reports exported from the routed design:

- `utilization.rpt`: `report_utilization`
- `utilization_hier.rpt`: `report_utilization -hierarchical`
- `timing_summary.rpt`: `report_timing_summary -max_paths 10`
- `worst_paths.rpt`: `report_timing -max_paths 10 -sort_by slack -path_type full -input_pins`

`check_timing` flags one input and one output with no I/O delay in every build. Those are the asynchronous UART pins `RsRx` and `RsTx`, so no I/O delay constraint applies.

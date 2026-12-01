# Implementation reports

Vivado 2025.2 implementation results for each build of the accelerator, on the Basys 3 (`xc7a35tcpg236-1`) with a 100 MHz clock constraint (10 ns period). All numbers are from the routed design.

## Comparison

| Build | Compute cycles | LUT | FF | DSP | BRAM | WNS | Fmax | Failing endpoints | Worst path |
|---|---|---|---|---|---|---|---|---|---|
| [01 LUT multiplier](01_sequential_mac_lut_multiplier/) | 512 | 1,276 | 2,355 | 0 | 0 | −0.731 ns | 93.2 MHz | 169 / 4,717 | `i` counter → operand mux → LUT multiply-add → `matrix_c` |
| [02 DSP multiplier](02_sequential_mac_dsp_multiplier/) | 512 | 858 | 2,319 | 1 | 0 | −0.048 ns | 99.5 MHz | 5 / 4,684 | `i` counter → operand mux → DSP48 multiply-add → `matrix_c` |
| [03 64-PE DSP array](03_dsp_array_64pe/) | 8 | 858 | 1,113 | 64 | 0 | **+0.610 ns** | **106.5 MHz** | **0 / 8,548** | `k` counter → 8:1 operand mux → broadcast to 8 DSPs |

Compute cycles are for N = 8. Fmax is 1 / (10 ns − WNS).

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

The same datapath with the multiply moved into a named `product` signal carrying `(* use_dsp = "yes" *)`. Vivado mapped both the multiply and the accumulate add into one DSP48E1, which removed 418 LUTs (−33%) compared with build 01.

WNS improved from −0.731 ns to −0.048 ns, and failing endpoints dropped from 169 to 5 (TNS −40.093 ns to −0.155 ns), but timing is still not met at 100 MHz. The worst path is 9.930 ns over 5 logic levels, split 51% logic and 49% routing:

| Stage | Delay (ns) |
|---|---|
| Counter register clock-to-out, fanout to 465 loads | 1.826 |
| Operand read mux (LUT6 + MUXF7 + MUXF8 + LUT6) to the DSP input | 2.806 |
| DSP48E1 multiply-add (A input to P output, unregistered) | 3.841 |
| DSP output fanout to 65 `matrix_c` registers | 1.458 |

### 03 64-PE output-stationary DSP array

One DSP48E1 per output element. Each PE accumulates its own `C[row][column]` in the DSP's P register, and every clock all 64 PEs add `A[row][k] * B[k][column]` for the current `k`, so compute takes N = 8 cycles instead of N³ = 512. Each row of PEs shares `A[row][k]` and each column shares `B[k][column]`, so the only operand selection is an 8:1 mux indexed by `k`. Load and transmit are unchanged.

Timing is met at 100 MHz with 0.610 ns of slack, and hold is met (WHS 0.091 ns). The 64:1 operand mux and the result fanout to 64 registers, which limited builds 01 and 02, are gone: each PE's result stays in its own DSP. FFs dropped by 1,206 because C now lives in the DSP P registers instead of fabric flip-flops, and LUT count is the same as build 02.

The worst path is 5.434 ns over 2 logic levels, and 83% of it is routing.

| Stage | Delay (ns) |
|---|---|
| `k` counter clock-to-out, fanout to 111 loads | 2.110 |
| 8:1 operand mux (LUT6 + MUXF7) | 0.516 |
| Operand broadcast to 8 DSP inputs | 2.808 |
| DSP48E1 setup at the A input (multiply-add into the P register) | 3.897 |

## Report files

Each build folder contains four reports exported from the routed design:

- `utilization.rpt`: `report_utilization`
- `utilization_hier.rpt`: `report_utilization -hierarchical`
- `timing_summary.rpt`: `report_timing_summary -max_paths 10`
- `worst_paths.rpt`: `report_timing -max_paths 10 -sort_by slack -path_type full -input_pins`

`check_timing` flags one input and one output with no I/O delay in every build. Those are the asynchronous UART pins `RsRx` and `RsTx`, so no I/O delay constraint applies.

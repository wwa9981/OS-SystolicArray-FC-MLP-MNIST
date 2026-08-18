# Output-Stationary Systolic Array based FC-MLP for MNIST Digit Recognition

A hardware inference accelerator for a 3-layer fully-connected MLP, written in
Verilog-2001 and verified against a bit-exact C golden model.

- **Network** : 784 → 30 → 20 → 10, sigmoid activation, argmax classifier
- **Compute** : 5×5 output-stationary systolic array (25 MAC PEs)
- **Precision** : INT8 fixed-point (Q4.4 weights / bias, Q1.7 activations, 16-bit accumulator with saturation)
- **Batch** : 5 images processed in parallel
- **Accuracy** : 99 / 100 on MNIST test images (1 miss: `test_data_0061`, 8→3)
- **Throughput** : ~5,890 cycles per batch of 5 images
- **Resources** : RAMB36 ×11, RAMB18 ×9, LUT 4,240, FF 1,131 (xc7z020, out-of-context)

---

## Credits

The reference architecture and all simulation data in this repository come from:

- **[yeshvanth-m/CNN-Handwritten-Digit-MNIST](https://github.com/yeshvanth-m/CNN-Handwritten-Digit-MNIST)**
  - `0_RTL/weight/w_*.mif` — trained weights (30 + 20 + 10 neurons)
  - `0_RTL/bias/b_*.mif`, `bias_l*.mif` — trained biases
  - `0_RTL/sigmoid.mif` — sigmoid lookup table (1024 × 8-bit)
  - `2_SIM/image/test_data_*.txt` — 101 MNIST test images (784 pixels + label)
  - Baseline design that this accelerator's dataflow was derived from

The RTL in this repository is an independent re-implementation built around a
systolic array; the trained parameters are reused as-is so that results can be
compared against the original design.

---

## Repository Layout

```
0_RTL/          synthesizable RTL + trained parameters
  weight/       w_<layer>_<neuron>.mif   (60 files)
  bias/         b_<layer>_<neuron>.mif, bias_l<layer>.mif
  sigmoid.mif   sigmoid LUT
1_TB/           class-based SystemVerilog testbench
  dpi/          C golden model (DPI-C)
2_SIM/          run scripts and test images
  image/        test_data_XXXX.txt  (101 images)
```

---

## RTL Components (`0_RTL/`)

### `npu_top.v` — top level
- Instantiates every block below and owns the control FSM
- **8 states** : `IDLE → LOAD → [CLR → CALC → DRAIN → WB] ×12 → SCAN → DONE`
  - The bracketed sequence repeats once per neuron group (L1 ×6, L2 ×4, L3 ×2)
- Layers are **counters, not states** — `r_layer_cnt` (0/1/2) selects the layer;
  only the buffer read/write base and the input count change per layer
- Handles the 1-cycle memory read latency by issuing addresses one cycle ahead
  and delaying the array enable (`r_sa_en`)
- Takes **9 independent parameters**; every other constant is derived internally
  as `localparam` (no `` `define `` anywhere in the RTL)

### `sa_os.v` — systolic array
- ROW × COL grid of `pe_os` (5 × 5 = 25 PEs), output-stationary
- **Input skew buffers** : row `r` data is delayed `r+1` cycles, column `c` weight
  `c+1` cycles, so operands meet at PE(r,c) exactly at cycle `r+c+1`
- **Enable pipeline** : `i_en` is delayed by the same `r+c+1` so the last streamed
  values are not dropped at the deeper PEs
- `o_done` pulses one cycle after the deepest PE finishes draining
  (`ROW+COL-1+1` cycles after the last enable)

### `pe_os.v` — processing element
- Signed 8×8 multiply, 16-bit accumulate
- **Saturating** accumulation (no wrap-around — a wrap would flip the sign and
  send the sigmoid to the opposite rail)
- Passes data right and weight down to the neighbouring PEs

### `weight_bank.v` / `weight_mem.v` — weight ROM
- One `weight_mem` per array column; bank `b` holds neurons `b, b+COL, b+2·COL, …`
  so the COL neurons of a group live in COL different banks and are read together
- Per-neuron `.mif` files are loaded into sub-ranges of one array — **no on-disk
  merging needed**; filenames are assembled from ASCII digits (Verilog-2001 safe)
- Each layer has its own ROM with its own read enable; the inactive layers are
  never addressed
- Synchronous read → **1 cycle latency**, infers BRAM

### `bias_mem.v` — bias ROM
- Returns COL biases (one per array column) for the current layer/group
- **Combinational read (0 cycle)** — the whole table is only 480 bits, so it maps
  to LUTs rather than BRAM
- Out-of-range neurons (last group when `NEURON % COL ≠ 0`) return 0

### `activator.v` — bias add + activation
- Processes **one array column per cycle**, so only ROW sigmoid LUTs are needed
  instead of ROW×COL (25 → 5 copies, BRAM18 13 → 3)
- Bias is Q4.4 and is shifted up by `DATA_WIDTH` to line up with the accumulator
- The add **saturates**; output order already matches the buffer word format, so
  the write-back needs no re-packing

### `sigmoid_mem.v` — activation LUT
- 1024 × 8-bit table, synchronous read
- Address is the accumulator's top `SIG_W` bits in **offset binary** (MSB inverted),
  so address 0 is the most negative input
- `x = (addr − 512) / 32`, `data = round(sigmoid(x) × 128)` → Q1.7, range 0–127
  (stays positive so the next layer's signed multiply behaves)

### `npu_buffer.v` — shared activation buffer
- Single memory, 844 words × 40 bit, holding **every** layer's input and output
- One word packs the same index of all ROW images → a read feeds the array directly
- Address map : `0–783` input · `784–813` L1 · `814–833` L2 · `834–843` L3
- Reads (CALC) and writes (LOAD/WB) never overlap in time, so **single-port is enough** —
  no ping-pong, no separate input buffer

### `max_finder.v` — argmax
- **Streaming** : one score per cycle, tracks running max and its index
- One instance per image, so all ROW images finish in `L3_NEURON` cycles with no
  gather register
- Unsigned compare (sigmoid output is always ≥ 0); ties keep the lower index

---

## Testbench Components (`1_TB/`)

Class-based (UVM-like) layered testbench with a bit-exact C golden model.

### Environment
- **`tb_top.sv`** — clock/reset, DUT instance (all parameters passed in), interface
  and probe hookup
- **`test_prog.sv`** / **`test.sv`** — program block and test class; starts the
  environment after reset
- **`environment.sv`** — instantiates and connects generator / driver / monitor /
  scoreboard / layer_checker and their mailboxes
- **`tb_define.sv`** — testbench-side macros; must match the DUT parameters

### Interfaces
- **`dut_if.sv`** — AXI4-Stream slave side (`tvalid`/`tready`/`tlast`/`tdata`) plus
  `o_result` / `o_irq` / `o_warn`, with clocking blocks
- **`probe_if.sv`** — whitebox probe of DUT internals (layer, group, raw systolic
  array output, activator output) for per-layer checking

### Stimulus
- **`transaction.sv`** — batch item : ROW images with pixels, label, RTL prediction,
  golden prediction, and per-layer activation vectors
- **`generator.sv`** — reads `test_data_XXXX.txt` files, packs them ROW at a time,
  zero-pads the final short batch
- **`driver.sv`** — drives the AXI4-Stream handshake, one 40-bit word per cycle
  (pixel `k` of all ROW images), asserts `tlast` on the final word

### Checking
- **`monitor.sv`** — waits for `o_irq`, samples `o_result` / `o_warn`, forwards to
  the scoreboard
- **`layer_checker.sv`** — compares **per-layer** RTL activations against the golden
  model through `probe_if` (catches errors that a final-prediction-only check would
  hide), writes `layer_result.log`
- **`scoreboard.sv`** — three-way comparison, classifying each image as:
  - `PASS` — RTL == golden == label
  - `RTL_ERROR` — RTL ≠ golden → **a real RTL bug**
  - `INFERENCE_FAIL` — RTL == golden but ≠ label → model limitation, not an RTL bug
  - Padding lanes of the final batch are skipped

### Golden Model
- **`dpi/npu_ref_model.cpp`** — C reference reproducing the RTL arithmetic
  **bit-exactly** (same saturation, same fixed-point alignment, same LUT addressing)
- **`dpi/npu_ref_dpi.sv`** — DPI-C import wrappers

---

## Running the Simulation

Requires Vivado (`xvlog` / `xelab` / `xsim` / `xsc` / `xcrg`).

```csh
cd 2_SIM
source source_sim.csh          # sets $sim and the `trun` alias

trun                           # all images in image/
trun -image_num 20             # first 20 images
trun -dir_name debug1          # custom output directory
trun -gui                      # Vivado GUI
trun -seed 42                  # fixed random seed
trun -waveform test_.../tb_top.wdb   # reopen a saved waveform only
```

Each run creates `test_YYYYMMDD_HHMMSS/` containing `xvlog.log`, `xelab.log`,
`test.log`, `layer_result.log`, `tb_top.wdb` and `cov_report/`.

---

## Is This an "NPU"?

Structurally it has the anatomy of one:

| NPU building block | This design |
|---|---|
| MAC engine | `sa_os` — 5×5 output-stationary systolic array |
| Weight memory hierarchy | `weight_bank` / `weight_mem`, banked per array column |
| Activation buffer | `npu_buffer`, reused across layers |
| Activation unit | `activator` + `sigmoid_mem` |
| Control sequencer | `npu_top` FSM |

**But it is more precisely a fixed-function inference accelerator, not a
general-purpose NPU:**

- **Weights cannot be changed at run time** — `weight_mem` / `bias_mem` have **no
  write ports**. They are ROMs burned at synthesis time via `$readmemb`, so running
  a different model requires **re-synthesis**.
- **The layer count is hard-coded in the FSM** — the layer decode is a 3-way case
  (`2'd0` / `2'd1` / `default`). Adding a fourth layer means editing RTL, not just
  changing a parameter.
- **There is no command interface** — a single `i_start` pulse is the entire control
  surface. A real NPU takes descriptors or a command queue.
- **Only FC layers and one activation function** — no convolution, pooling, ReLU or
  softmax.

**On the model type:** every layer is dense, and the 784-pixel input is treated as a
flat 1-D vector with no spatial structure — so this is an **FC-MLP**, *not* a CNN.
It is a DNN in the loose sense (two hidden layers), but "FC-MLP" is the precise term.

---

## Enhancements

<!-- to be filled in -->


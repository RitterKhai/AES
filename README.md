# AES RTL

Thiết kế SystemVerilog cho mã hóa và giải mã AES. Các core hỗ trợ khóa 128, 192 và 256 bit. Flow UVM, synthesis và layout của đồ án dùng AES-128.

## Mô phỏng

Chạy từ thư mục gốc trên Linux hoặc WSL.

- Verilator, C++ compiler, GNU Make và Python 3 để chạy mô phỏng mã nguồn mở.
- Synopsys VCS, UVM và Verdi để chạy regression AES-128 và tạo waveform FSDB. Đặt `VERDI_HOME` nếu script chưa tìm thấy Verdi.

```bash
bash verif/run.sh sv 20
bash run_vcs_aes128_uvm_fsdb.sh aes_smoke_test 100
bash run_vcs_aes128_uvm_regression.sh 100
```

## Synthesis, layout, Formality và STA

Nạp công cụ và license trước khi chạy. Flow dùng Design Compiler, IC Compiler Classic, Formality, PrimeTime và bộ Nangate45 của bài lab. Đặt bộ thư viện tại `layout/lib/icc_lab` và trỏ `NANGATE_PDK` tới thư mục đó. Layout đối chiếu SHA-256 của thư viện, netlist và constraints với cấu hình đã chọn trong `layout/layout_config.tcl`.

```bash
export NANGATE_PDK="$PWD/layout/lib/icc_lab"
bash synth/run_synth_nangate45.sh
make -C layout full

# Thay <run-id> bằng thư mục export mà layout vừa tạo.
EXPORT_DIR="$PWD/layout/outputs_nangate45/<run-id>"
bash formal/run_formality.sh synth "$EXPORT_DIR"
bash STA/run_sta.sh "$EXPORT_DIR"
```

## Design Rule Check và Layout Versus Schematic

Các script Python kiểm tra GDS dùng KLayout 0.30.13 trên Windows. Đặt bản cài đặt dưới `drc_lvs/tools/klayout-0.30.13-win64` sao cho script tìm thấy `klayout_app.exe`. Tải các đầu vào có URL và SHA-256 trong `drc_lvs/freepdk45_inputs/SOURCES_SHA256.txt` vào cùng thư mục. Bản dịch rule antenna và geometry của môn học dùng `layout/lib/icc_lab/verify/drc/calibreDRC.rul` từ bộ lab.

```powershell
New-Item -ItemType Directory -Force drc_lvs/runs | Out-Null
python drc_lvs/run_gds_checks.py --release layout
```

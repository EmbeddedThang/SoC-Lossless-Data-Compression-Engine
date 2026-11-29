# SoC Lossless Data Compression Engine — RLE

Phần thiết kế và kiểm chứng bộ **Run-Length Encoding (RLE)** bằng Verilog cho đề tài SoC – Lossless Data Compression Engine.

**Người thực hiện:** Nguyễn Việt Thành — MSSV 23200144.  
**Nhánh:** `RLE`. **Nền tảng hướng tới:** DE2-115 (Cyclone IV E), kết nối với hệ thống Nios II qua một khối giao tiếp riêng.

## 1. Phạm vi và trạng thái

Bộ mã gồm encoder, decoder, testbench tự kiểm tra và các script mô phỏng, tổ chức tương tự nhánh Huffman. RTL dùng Verilog-2001; testbench chạy ở chế độ SystemVerilog để sử dụng `$fatal`.

**Đã kiểm chứng:** mô phỏng Icarus Verilog 12.0, tổng cộng 240 block (80 encoder, 80 decoder, 80 nối encoder–decoder). RTL cũng đã biên dịch ở chế độ Verilog-2005 không có cảnh báo.

**Chưa kiểm chứng:** tổng hợp/fitting Quartus, timing, tài nguyên và chạy trên board. Repository này cung cấp lõi RLE dạng luồng; chưa chứa Avalon-MM wrapper, Platform Designer system hoặc chương trình Nios II. Các lệnh ModelSim/Questa được cung cấp để chạy lại, chưa được thực thi trong môi trường kiểm tra hiện tại.

## 2. Nguyên lý và định dạng dữ liệu

Mỗi dãy byte liên tiếp giống nhau được thay bằng hai byte theo thứ tự:

| Byte | Nội dung | Giá trị |
|---|---|---|
| 0 | `count` – số lần lặp | 1–255 |
| 1 | `value` – byte dữ liệu | 0–255 |

Ví dụ `AAAABBBCCDAA` (12 byte) → `(4,A) (3,B) (2,C) (1,D) (2,A)` (10 byte).

Dãy 256 byte `AA` được tách thành `(255,AA), (1,AA)`; không dùng count bằng 0 để biểu diễn 256. Mọi byte, bao gồm `00` và `FF`, đều là dữ liệu hợp lệ.

- Không có header hoặc ký tự escape. Ranh giới block truyền bằng tín hiệu `last`, ngoài luồng dữ liệu 8 bit.
- `in_last` của encoder đi kèm byte gốc cuối cùng; `out_last` đi kèm byte **value cuối cùng** của block nén.
- Decoder nhận đúng cùng định dạng và tái tạo `out_last` ở byte giải nén cuối cùng.
- Block phải có ít nhất một byte. Không có giới hạn kích thước block trong lõi vì không lưu toàn bộ block.
- Nếu lưu vào RAM/file hoặc truyền qua DMA, phần tích hợp phải giữ độ dài block nén hoặc thông tin ranh giới để tái tạo `in_last`.

Với N byte đầu vào và R run sau khi tách ở 255, kích thước đầu ra là **2R byte**. Tỷ lệ kích thước nén/gốc là `2R/N`; tiết kiệm là `(1 − 2R/N) × 100%`. Dữ liệu không lặp có thể tăng lên gấp đôi. Đây là đặc điểm của định dạng RLE này.

## 3. Giao diện

| Tín hiệu | Chiều ở mỗi lõi | Ý nghĩa |
|---|---|---|
| `clk` | vào | Clock; testbench dùng 50 MHz |
| `rst_n` | vào | Reset bất đồng bộ, mức thấp |
| `in_valid`, `in_data[7:0]`, `in_last` | vào | Byte và cờ cuối block |
| `in_ready` | ra | Lõi sẵn sàng nhận byte |
| `out_valid`, `out_data[7:0]`, `out_last` | ra | Byte đầu ra và cờ cuối block |
| `out_ready` | vào | Bên nhận sẵn sàng |
| `busy` | ra | Đang xử lý block, kể cả thời gian chờ |
| `cycle_cnt[31:0]` | ra | Số chu kỳ từ sau byte vào đầu tiên đến handshake đầu ra cuối; bao gồm stall; giữ sau khi xong và đặt lại khi nhận block mới |
| `error` | ra, chỉ decoder | Phát hiện count=0 hoặc `in_last` nằm ở byte count |

Byte chỉ được truyền ở cạnh lên khi `valid && ready`. Khi `valid=1, ready=0`, bên gửi phải giữ nguyên `valid`, `data`, `last`. Hai lõi giữ ổn định đầu ra trong điều kiện này.

`cycle_cnt` là bộ đếm 32 bit có thể tràn với block hoặc thời gian stall quá dài. Không dùng nó làm bộ đếm độ dài dữ liệu.

## 4. Encoder

Encoder giữ run hiện tại bằng hai thanh ghi `run_value`, `run_count` và giữ cặp đang phát bằng `emit_value`, `emit_count`.

| Trạng thái | Hoạt động |
|---|---|
| `EMPTY` | Nhận byte đầu; nếu cũng là byte cuối thì phát cặp `(1,value)` |
| `RUN` | Tăng count khi byte giống nhau và count <255; chốt run khi gặp byte khác hoặc byte cuối |
| `COUNT` | Phát count, chờ bên nhận chấp nhận |
| `VALUE` | Phát value; tiếp tục run mới hoặc kết thúc block |

Khi nhận byte khác hoặc run đủ 255, lõi giữ byte mới làm run kế tiếp rồi phát run cũ. Nếu byte mới cũng là byte cuối, `pending_last` bảo đảm cặp cuối vẫn được phát đầy đủ. Lõi tạm ngừng nhận đầu vào khi phát cặp; không cam kết thông lượng một byte vào mỗi chu kỳ cho mọi dữ liệu.

## 5. Decoder và xử lý lỗi

| Trạng thái | Hoạt động |
|---|---|
| `COUNT` | Đọc count, kiểm tra count khác 0 và cờ last hợp lệ |
| `VALUE` | Đọc byte value và giữ cờ cuối block |
| `EMIT` | Phát value đúng count lần; chỉ giảm bộ đếm khi đầu ra được chấp nhận |
| `DROP` | Khi có lỗi, bỏ phần còn lại đến byte có `in_last` |

`error` giữ mức 1 sau block lỗi và được xóa khi nhận byte đầu block tiếp theo hợp lệ, hoặc khi reset. Một số byte từ các cặp hợp lệ trước lỗi có thể đã phát ra; lõi không hoàn tác chúng. Bên tích hợp cần bỏ kết quả block lỗi.

Nếu nguồn không gửi byte tiếp theo hoặc thiếu `in_last`, lõi chờ; không có timeout nội bộ hay cơ chế tự xác định độ dài block. Reset hủy block đang xử lý.

## 6. Cấu trúc mã

| File/thư mục | Nội dung |
|---|---|
| `rle_encoder.v` | RTL nén RLE |
| `rle_decoder.v` | RTL giải nén và báo lỗi |
| `tb_rle_encoder.v` | So sánh byte nén với mô hình RLE tham chiếu |
| `tb_rle_decoder.v` | Tạo dữ liệu nén bằng mô hình tham chiếu, so sánh byte giải nén với dữ liệu gốc |
| `tb_rle_roundtrip.v` | Nối trực tiếp encoder → decoder, so sánh từng byte gốc |
| `run_tests.sh` | Chạy toàn bộ testbench bằng Icarus |
| `run_all.do` | Chạy cả ba testbench trong ModelSim/Questa |
| `run_encoder_wave.do`, `run_decoder_wave.do` | Mở waveform trong ModelSim/Questa |
| `results/*.log` | Log mô phỏng thực tế |
| `images/*.svg` | Waveform trích từ VCD thực tế |
| `tools/render_waveforms.py` | Tái tạo hình waveform bằng Python chuẩn |

## 7. Chạy mô phỏng

### Icarus Verilog (Linux/WSL)

Cài `iverilog` và `vvp`, sau đó chạy tại thư mục repository:

```bash
bash run_tests.sh
python3 tools/render_waveforms.py
```

Script tạo VCD tại `results/`. File VCD không commit vì có thể tạo lại từ testbench. Mỗi testbench có timeout; sai dữ liệu, sai `last` hoặc thay đổi dữ liệu lúc stall sẽ gọi `$fatal`.

### ModelSim / Questa

Mở ModelSim, chuyển thư mục làm việc về nơi chứa mã RLE, rồi nhập ở Transcript:

```tcl
do run_all.do
```

Xem waveform encoder hoặc decoder bằng:

```tcl
do run_encoder_wave.do
```

```tcl
do run_decoder_wave.do
```

Script waveform chạy 20 µs để xem phần đầu mô phỏng; dùng `run -all` để tiếp tục toàn bộ bài kiểm tra. Với chế độ dòng lệnh, chạy `vsim -c -do "do run_all.do; quit -f"`.

## 8. Nội dung kiểm chứng và kết quả

| Nhóm kiểm tra | Nội dung |
|---|---|
| Biên run | 1, 2, 254, 255, 256, 510, 511 byte giống nhau |
| Block dài | 4096 byte giống nhau và 4096 byte xen kẽ |
| Miền byte | Đủ 256 giá trị từ `00` đến `FF` |
| Ngẫu nhiên | Dữ liệu byte ngẫu nhiên, run có cấu trúc và bảng ký hiệu nhỏ |
| Điều khiển luồng | Chèn khoảng trống đầu vào và backpressure đầu ra, seed cố định |
| Giao thức đầu ra | So sánh từng byte, vị trí last và giữ ổn định trong stall |
| Reset | Hủy block chưa kết thúc; reset khi đầu ra valid bị giữ trong 6 chu kỳ |
| Lỗi decoder | Count=0, block kết thúc ở byte count, bỏ block lỗi và nhận block mới |
| Liên tiếp | 80 block/testbench, không reset giữa các block kiểm tra dữ liệu |

Kết quả thực tế trên Icarus Verilog 12.0:

```text
PASS tb_rle_encoder: 80 blocks
PASS tb_rle_decoder: 80 blocks
PASS tb_rle_roundtrip: 80 blocks
```

Các phép kiểm tra trên chứng minh đúng với bộ vector đã chạy; không thay thế kiểm chứng hình thức hoặc kiểm thử phần cứng.

![Encoder waveform](images/waveform_encoder.svg)

![Decoder waveform](images/waveform_decoder.svg)

Các hình thể hiện 2000 ns đầu mô phỏng, gồm reset, giữ đầu ra khi stall, reset giữa giao dịch và các giao dịch đầu. Giá trị bus hiển thị hệ hexadecimal; trục thời gian tính bằng ns. Đây là hình dựng từ VCD, không phải ảnh chụp ModelSim.

## 9. Hướng tích hợp SoC

Khi tích hợp với Nios II, có thể đặt FIFO vào/ra và thanh ghi điều khiển/trạng thái quanh lõi, rồi nối qua Avalon-MM hoặc bộ chuyển sang luồng. Wrapper cần tạo `in_last` theo độ dài dữ liệu, truyền backpressure và theo dõi kết thúc ở handshake `out_valid && out_ready && out_last`. Nếu cấp phát RAM cho kết quả nén, cần tối thiểu `2N` byte cho N byte đầu vào trong trường hợp xấu nhất.

Các phần wrapper, DMA, chương trình CPU, pin assignment và project Quartus là công việc tích hợp tiếp theo; không thuộc các kết quả mô phỏng được công bố ở trên.

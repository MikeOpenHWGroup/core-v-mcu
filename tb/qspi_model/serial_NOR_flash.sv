// Copyright 2026 Eclipse Foundation
//
// This repository and the accompanying materials are made available under
// the terms of the Solderpad-2.1 License which accompanies this
// distribution, and is available at https://solderpad.org/licenses/SHL-2.1/
//
// AI Disclosure: This file was largely AI-generated. The AI-generated
// portions are made available under CC0-1.0 and not subject to the
// repository's license. The human contributor has reviewed and verified
// that the content is correct.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1 AND CC0-1.0
// Assisted-by: Anthropic Claude Opus 5.5
//
// Behavioral model of a 128 Mbit (16 MByte) SPI/Dual/Quad serial NOR flash.
//
// Independently written from the publicly documented serial flash command set.
// It is modelled on the GigaDevice Semiconductor GD25Q128B Serial NOR Flash memory,
// and returns that family's manufacturer and device IDs.
//
// Pins:  si = IO0, so = IO1, wp = IO2 (WP#), hold = IO3 (HOLD#), cs = CS# (active low).
// SPI modes 0 and 3: inputs are sampled on rising sclk, outputs change on falling sclk.
//
// Supported commands:
//   06 write enable          04 write disable         01 write status (1 or 2 bytes)
//   05 read status 1         35 read status 2         9F JEDEC ID
//   90 manufacturer/device   AB release/device ID     B9 deep power-down
//   03 read                  0B fast read             3B dual output read
//   6B quad output read      BB dual I/O read         EB quad I/O read
//   02 page program          32 quad page program     20 erase 4 KB
//   52 erase 32 KB           D8 erase 64 KB           60/C7 chip erase
//   66 reset enable          99 reset
//
// Not modelled: block protection, erase/program suspend, security registers,
// continuous read mode, and checks of AC timing.
// Unsupported or illegal commands are ignored with a warning.

module serial_NOR_flash #(
  parameter string   initfile = "",     // $readmemh byte image; empty means fully erased
  parameter realtime TClqv    = 7ns,    // sclk low to output valid, and cs high to Hi-Z
  parameter realtime TWrsr    = 2ms,    // status register write time
  parameter realtime TPp      = 700us,  // page program time
  parameter realtime TSe      = 100ms,  // 4 KB erase time
  parameter realtime TBe32    = 200ms,  // 32 KB erase time
  parameter realtime TBe64    = 400ms,  // 64 KB erase time
  parameter realtime TCe      = 60s     // chip erase time
) (
  input sclk,
  inout si,
  input cs,
  inout wp,
  inout hold,
  inout so
);

  localparam int unsigned MemBytes  = 1 << 24;
  localparam int unsigned PageBytes = 256;

  localparam logic [7:0] ManufacturerId = 8'hC8;
  localparam logic [7:0] MemoryType     = 8'h40;
  localparam logic [7:0] Capacity       = 8'h18;
  localparam logic [7:0] DeviceId       = 8'h17;

  typedef enum logic [7:0] {
    OpWriteStatus   = 8'h01,
    OpPageProgram   = 8'h02,
    OpRead          = 8'h03,
    OpWriteDisable  = 8'h04,
    OpReadStatus1   = 8'h05,
    OpWriteEnable   = 8'h06,
    OpFastRead      = 8'h0B,
    OpErase4K       = 8'h20,
    OpQuadProgram   = 8'h32,
    OpReadStatus2   = 8'h35,
    OpDualOutRead   = 8'h3B,
    OpErase32K      = 8'h52,
    OpChipEraseAlt  = 8'h60,
    OpResetEnable   = 8'h66,
    OpQuadOutRead   = 8'h6B,
    OpReadMfrDevice = 8'h90,
    OpReset         = 8'h99,
    OpReadJedecId   = 8'h9F,
    OpRelease       = 8'hAB,
    OpPowerDown     = 8'hB9,
    OpDualIoRead    = 8'hBB,
    OpChipErase     = 8'hC7,
    OpErase64K      = 8'hD8,
    OpQuadIoRead    = 8'hEB
  } opcode_e;

  typedef enum {
    PhCommand,  // receiving the opcode
    PhAddress,  // receiving the address (and mode bits, for BB and EB)
    PhDummy,    // counting dummy clocks
    PhDataIn,   // receiving data bytes
    PhDataOut,  // driving data bytes
    PhDone,     // complete: cs must rise before another clock for the command to execute
    PhIgnore    // illegal or rejected command: wait for cs to rise
  } phase_e;

  logic [7:0] mem [MemBytes];
  logic [7:0] page_buf [PageBytes];

  // Device state
  logic    wel = 1'b0;         // write enable latch
  logic    srp0 = 1'b0;        // status register protect
  logic    qe = 1'b0;          // quad enable
  logic    powered_down = 1'b0;
  logic    reset_armed = 1'b0;
  realtime busy_until = 0;

  // State of the current command. Written by the input process only.
  phase_e      phase = PhIgnore;
  logic        selected = 1'b0;
  logic [7:0]  opcode = '0;
  logic [31:0] shift_in = '0;
  int unsigned bit_cnt = 0;
  int unsigned addr_bits = 0;
  int unsigned addr_lanes = 1;
  int unsigned data_lanes = 1;
  int unsigned dummy_clks = 0;
  phase_e      data_phase = PhDone;  // the phase that follows address and dummy clocks
  logic [23:0] addr = '0;
  int unsigned bytes_in = 0;

  // Output state. Written by the output process only.
  logic [7:0]  shift_out = '0;
  int unsigned out_bits = 0;
  int unsigned out_idx = 0;
  logic [3:0]  io_out = '0;
  logic [3:0]  io_oe = '0;

  assign si   = io_oe[0] ? io_out[0] : 1'bz;
  assign so   = io_oe[1] ? io_out[1] : 1'bz;
  assign wp   = io_oe[2] ? io_out[2] : 1'bz;
  assign hold = io_oe[3] ? io_out[3] : 1'bz;

  initial begin : init_memory
    foreach (mem[i]) mem[i] = 8'hFF;
    if (initfile != "") $readmemh(initfile, mem);
  end

  function automatic logic is_busy();
    return $realtime < busy_until;
  endfunction

  // HOLD# is only a hold input while quad mode is disabled.
  function automatic logic is_held();
    return !qe && (hold === 1'b0);
  endfunction

  function automatic logic [31:0] shift_lanes(logic [31:0] value, int unsigned lanes);
    case (lanes)
      4:       return {value[27:0], hold, wp, so, si};
      2:       return {value[29:0], so, si};
      default: return {value[30:0], si};
    endcase
  endfunction

  function automatic logic [7:0] read_byte(int unsigned idx);
    case (opcode)
      OpReadStatus1:   return {srp0, 5'b0, wel | is_busy(), is_busy()};
      OpReadStatus2:   return {6'b0, qe, 1'b0};
      OpRelease:       return DeviceId;
      OpReadMfrDevice: return (addr[0] ^ idx[0]) ? DeviceId : ManufacturerId;
      OpReadJedecId: begin
        case (idx % 3)
          0:       return ManufacturerId;
          1:       return MemoryType;
          default: return Capacity;
        endcase
      end
      default: return mem[addr + idx[23:0]];  // 24-bit sum: wraps at the top of the array
    endcase
  endfunction

  // Set up the phases that follow the opcode.
  function automatic void expect_phases(int unsigned abits, int unsigned alanes,
                                        int unsigned dummies, phase_e next, int unsigned dlanes);
    addr_bits  = abits;
    addr_lanes = alanes;
    dummy_clks = dummies;
    data_phase = next;
    data_lanes = dlanes;
    if (abits != 0) phase = PhAddress;
    else if (dummies != 0) phase = PhDummy;
    else phase = next;
  endfunction

  function automatic void reject(string reason);
    $warning("%m: command %02h ignored: %s", opcode, reason);
    phase = PhIgnore;
  endfunction

  function automatic void decode_opcode();
    logic was_armed;
    was_armed   = reset_armed;
    reset_armed = 1'b0;

    if (powered_down && opcode != OpRelease) begin
      reject("device is in deep power-down");
      return;
    end
    if (is_busy() && !(opcode inside {OpReadStatus1, OpReadStatus2, OpResetEnable, OpReset})) begin
      reject("device is busy");
      return;
    end
    if (!wel && opcode inside {OpWriteStatus, OpPageProgram, OpQuadProgram, OpErase4K, OpErase32K,
                               OpErase64K, OpChipErase, OpChipEraseAlt}) begin
      reject("write enable latch is not set");
      return;
    end
    if (!qe && opcode inside {OpQuadOutRead, OpQuadIoRead, OpQuadProgram}) begin
      reject("quad enable bit is not set");
      return;
    end

    case (opcode)
      OpWriteEnable, OpWriteDisable, OpChipErase, OpChipEraseAlt, OpPowerDown, OpResetEnable:
        expect_phases(0, 1, 0, PhDone, 1);
      OpReset: begin
        if (was_armed) expect_phases(0, 1, 0, PhDone, 1);
        else reject("not preceded by reset enable");
      end
      OpWriteStatus:                                expect_phases(0, 1, 0, PhDataIn, 1);
      OpReadStatus1, OpReadStatus2, OpReadJedecId:  expect_phases(0, 1, 0, PhDataOut, 1);
      OpRelease:                                    expect_phases(0, 1, 24, PhDataOut, 1);
      OpReadMfrDevice, OpRead:                      expect_phases(24, 1, 0, PhDataOut, 1);
      OpFastRead:                                   expect_phases(24, 1, 8, PhDataOut, 1);
      OpDualOutRead:                                expect_phases(24, 1, 8, PhDataOut, 2);
      OpQuadOutRead:                                expect_phases(24, 1, 8, PhDataOut, 4);
      OpDualIoRead:                                 expect_phases(32, 2, 0, PhDataOut, 2);
      OpQuadIoRead:                                 expect_phases(32, 4, 4, PhDataOut, 4);
      OpPageProgram:                                expect_phases(24, 1, 0, PhDataIn, 1);
      OpQuadProgram:                                expect_phases(24, 1, 0, PhDataIn, 4);
      OpErase4K, OpErase32K, OpErase64K:            expect_phases(24, 1, 0, PhDone, 1);
      default:                                      reject("not supported by this model");
    endcase
  endfunction

  function automatic void erase(int unsigned bytes, realtime duration);
    int unsigned base;
    base = int'(addr) & ~(bytes - 1);
    for (int unsigned i = 0; i < bytes; i++) mem[base + i] = 8'hFF;
    start_busy(duration);
  endfunction

  // Every self-timed operation consumes the write enable latch.
  function automatic void start_busy(realtime duration);
    busy_until = $realtime + duration;
    wel        = 1'b0;
  endfunction

  function automatic void program_page();
    logic [23:0] target;
    for (int unsigned i = 0; i < PageBytes; i++) begin
      target      = {addr[23:8], i[7:0]};
      mem[target] = mem[target] & page_buf[i];  // programming can only clear bits
    end
    start_busy(TPp);
  endfunction

  function automatic void write_status();
    if (srp0 && wp === 1'b0) begin
      $warning("%m: write status ignored: protected by SRP0 and WP#");
      wel = 1'b0;
      return;
    end
    srp0 = page_buf[0][7];
    qe   = (bytes_in > 1) ? page_buf[1][1] : 1'b0;  // a one-byte write clears status 2
    start_busy(TWrsr);
  endfunction

  // Act on a command when cs rises. Commands that change state need a whole number of bytes.
  function automatic void end_command();
    if (opcode == OpRelease && phase inside {PhDummy, PhDataOut}) powered_down = 1'b0;
    if (phase == PhDone) begin
      case (opcode)
        OpWriteEnable:               wel = 1'b1;
        OpWriteDisable:              wel = 1'b0;
        OpPowerDown:                 powered_down = 1'b1;
        OpResetEnable:               reset_armed = 1'b1;
        OpErase4K:                   erase(4 * 1024, TSe);
        OpErase32K:                  erase(32 * 1024, TBe32);
        OpErase64K:                  erase(64 * 1024, TBe64);
        OpChipErase, OpChipEraseAlt: erase(MemBytes, TCe);
        OpReset: begin
          wel        = 1'b0;
          busy_until = 0;
        end
        default: ;
      endcase
    end else if (phase == PhDataIn && bytes_in != 0 && bit_cnt == 0) begin
      if (opcode == OpWriteStatus) write_status();
      else program_page();
    end else if (phase == PhDataIn || (phase == PhAddress && data_phase != PhDataOut)) begin
      $warning("%m: command %02h ignored: cs rose part-way through it", opcode);
    end
  endfunction

  function automatic void begin_command();
    phase    = PhCommand;
    bit_cnt  = 0;
    bytes_in = 0;
    foreach (page_buf[i]) page_buf[i] = 8'hFF;
  endfunction

  function automatic void sample_inputs();
    case (phase)
      PhCommand: begin
        shift_in = shift_lanes(shift_in, 1);
        bit_cnt++;
        if (bit_cnt == 8) begin
          bit_cnt = 0;
          opcode  = shift_in[7:0];
          decode_opcode();
        end
      end
      PhAddress: begin
        shift_in = shift_lanes(shift_in, addr_lanes);
        bit_cnt += addr_lanes;
        if (bit_cnt == addr_bits) begin
          bit_cnt = 0;
          addr    = (addr_bits == 32) ? shift_in[31:8] : shift_in[23:0];
          if (addr_bits == 32 && shift_in[5:4] == 2'b10) begin
            $warning("%m: continuous read mode is not supported by this model");
          end
          phase = (dummy_clks != 0) ? PhDummy : data_phase;
        end
      end
      PhDummy: begin
        bit_cnt++;
        if (bit_cnt == dummy_clks) begin
          bit_cnt = 0;
          phase   = data_phase;
        end
      end
      PhDataIn: begin
        shift_in = shift_lanes(shift_in, data_lanes);
        bit_cnt += data_lanes;
        if (bit_cnt == 8) begin
          bit_cnt = 0;
          // Program data wraps within the page. Status data always starts at index 0.
          if (opcode == OpWriteStatus) page_buf[bytes_in[7:0]] = shift_in[7:0];
          else page_buf[addr[7:0] + bytes_in[7:0]] = shift_in[7:0];
          bytes_in++;
        end
      end
      PhDone:  reject("extra clocks before cs rose");
      default: ;
    endcase
  endfunction

  always @(posedge sclk or cs) begin : input_process
    if (cs !== 1'b0) begin
      if (selected) end_command();
      selected = 1'b0;
      phase    = PhIgnore;
    end else if (!selected) begin
      selected = 1'b1;
      begin_command();
    end else if (!is_held()) begin
      sample_inputs();
    end
  end

  always @(negedge sclk or posedge cs) begin : output_process
    if (cs !== 1'b0) begin
      out_bits = 0;
      out_idx  = 0;
      io_oe <= #(TClqv) 4'b0000;
    end else if (phase == PhDataOut && !is_held()) begin
      if (out_bits == 0) begin
        shift_out = read_byte(out_idx);
        out_idx++;
        out_bits = 8;
      end
      case (data_lanes)
        4: begin
          io_out <= #(TClqv) shift_out[7:4];
          io_oe  <= #(TClqv) 4'b1111;
        end
        2: begin
          io_out <= #(TClqv) {2'b00, shift_out[7:6]};
          io_oe  <= #(TClqv) 4'b0011;
        end
        default: begin
          io_out <= #(TClqv) {2'b00, shift_out[7], 1'b0};
          io_oe  <= #(TClqv) 4'b0010;
        end
      endcase
      shift_out = shift_out << data_lanes;
      out_bits -= data_lanes;
    end
  end

endmodule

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
// Checks on signals inside the DUT. The bind statements at the end attach them, so the RTL is not
// edited. A failed check is an ordinary testbench error, and its message gives the instance.

// Round-robin arbiter: one grant at a time, only to a requester, and nobody is granted twice while
// another requester waits.
module udma_arbiter_checks #(
  parameter int unsigned N = 8
) (
  input logic         clk_i,
  input logic         rstn_i,
  input logic [N-1:0] req_i,
  input logic [N-1:0] grant_o,
  input logic         grant_ack_i,
  input logic         anyGrant_o
);
  import udma_tb_pkg::dut_error;

  string path;
  initial path = $sformatf("%m");

  logic [N-1:0] passed_by [N];  // who was granted while each requester waited

  OneGrant: assert property (@(posedge clk_i) disable iff (!rstn_i) $onehot0(grant_o))
    else dut_error($sformatf("%m: more than one grant: %b", $sampled(grant_o)));

  GrantToRequester: assert property (
    @(posedge clk_i) disable iff (!rstn_i) (grant_o & ~req_i) == '0)
    else dut_error($sformatf("%m: grant %b without a request", $sampled(grant_o)));

  RequestGetsGrant: assert property (
    @(posedge clk_i) disable iff (!rstn_i) (|req_i) == (|grant_o) && anyGrant_o == (|grant_o))
    else dut_error($sformatf("%m: requests %b, grants %b, anyGrant %b", $sampled(req_i),
                            $sampled(grant_o), $sampled(anyGrant_o)));

  always @(posedge clk_i or negedge rstn_i) begin : fairness
    for (int unsigned i = 0; i < N; i++) begin
      if (!rstn_i || !req_i[i] || (grant_ack_i && grant_o[i])) begin
        passed_by[i] <= '0;
      end else if (grant_ack_i) begin
        if ((passed_by[i] & grant_o) != '0) begin
          dut_error($sformatf("%s: another requester was granted twice while %0d waited", path, i));
        end
        passed_by[i] <= passed_by[i] | grant_o;
      end
    end
  end
endmodule

// A requesting channel is served within a fixed number of cycles. Cycles in which the L2 withholds
// its grant do not count, because the testbench sets their number.
module udma_wait_checks #(
  parameter int unsigned N = 8
) (
  input logic         clk_i,
  input logic         rstn_i,
  input logic [N-1:0] req,
  input logic [N-1:0] gnt,
  input logic         l2_req,
  input logic         l2_gnt
);
  import udma_tb_pkg::dut_error;

  string path;
  initial path = $sformatf("%m");

  // Everything ahead of the channel: the other channels, the four-entry FIFO and the pipeline.
  // Each takes up to two L2 accesses, because an unaligned transfer is split.
  localparam int unsigned MaxWait = 2 * (N + 8);

  int unsigned waited [N];

  always @(posedge clk_i or negedge rstn_i) begin : count_wait
    for (int unsigned i = 0; i < N; i++) begin
      if (!rstn_i || !req[i] || gnt[i]) begin
        waited[i] <= 0;
      end else if (!l2_req || l2_gnt) begin
        waited[i] <= waited[i] + 1;
        if (waited[i] == MaxWait) begin
          dut_error($sformatf("%s: channel %0d not served in %0d cycles", path, i, MaxWait));
        end
      end
    end
  end
endmodule

// Read data goes back to the channels in the order of their grants, and only when they can take it.
module udma_tx_channels_checks #(
  parameter int unsigned N = 8
) (
  input logic         clk_i,
  input logic         rstn_i,
  input logic [N-1:0] req,
  input logic [N-1:0] gnt,
  input logic [N-1:0] valid,
  input logic [N-1:0] ready
);
  import udma_tb_pkg::dut_error;

  string path;
  initial path = $sformatf("%m");

  int unsigned granted [$];

  GrantToRequester: assert property (@(posedge clk_i) disable iff (!rstn_i) (gnt & ~req) == '0)
    else dut_error($sformatf("%m: grant %b without a request", $sampled(gnt)));

  OneResponse: assert property (@(posedge clk_i) disable iff (!rstn_i) $onehot0(valid))
    else dut_error($sformatf("%m: data for more than one channel: %b", $sampled(valid)));

  ResponseAccepted: assert property (
    @(posedge clk_i) disable iff (!rstn_i) (valid & ~ready) == '0)
    else dut_error($sformatf("%m: data lost, channels %b cannot take it",
                            $sampled(valid & ~ready)));

  always @(posedge clk_i or negedge rstn_i) begin : response_order
    if (!rstn_i) begin
      granted.delete();
    end else begin
      for (int unsigned i = 0; i < N; i++) begin
        if (valid[i]) begin
          if (granted.size() == 0) begin
            dut_error($sformatf("%s: data for channel %0d, which has no request pending", path, i));
          end else begin
            automatic int unsigned owner = granted.pop_front();
            if (owner != i) begin
              dut_error($sformatf("%s: data for channel %0d went to channel %0d", path, owner, i));
            end
          end
        end
      end
      for (int unsigned i = 0; i < N; i++) begin
        if (gnt[i]) granted.push_back(i);
      end
    end
  end
endmodule

// At most one receive channel is accepted at a time, and only while it offers data.
module udma_rx_channels_checks #(
  parameter int unsigned N = 8
) (
  input logic         clk_i,
  input logic         rstn_i,
  input logic [N-1:0] req,
  input logic [N-1:0] ready
);
  import udma_tb_pkg::dut_error;

  OneAccepted: assert property (@(posedge clk_i) disable iff (!rstn_i) $onehot0(ready))
    else dut_error($sformatf("%m: more than one channel accepted: %b", $sampled(ready)));

  AcceptRequester: assert property (@(posedge clk_i) disable iff (!rstn_i) (ready & ~req) == '0)
    else dut_error($sformatf("%m: channel accepted without a request: %b",
                            $sampled(ready & ~req)));
endmodule

// FIFO that requests its own data: it must have room for everything it has asked for, and only
// receive what it asked for.
module udma_tx_fifo_checks #(
  parameter int unsigned Depth = 2
) (
  input logic                   clk_i,
  input logic                   rstn_i,
  input logic                   clr_i,
  input logic                   req_o,
  input logic                   gnt_i,
  input logic                   valid_i,
  input logic                   ready_o,
  input logic [$clog2(Depth):0] elements
);
  import udma_tb_pkg::dut_error;

  string path;
  initial path = $sformatf("%m");

  int unsigned pending;

  NoOverflow: assert property (@(posedge clk_i) disable iff (!rstn_i) valid_i |-> ready_o)
    else dut_error($sformatf("%m: data lost, the FIFO is full"));

  RequestHeld: assert property (
    @(posedge clk_i) disable iff (!rstn_i || clr_i) req_o && !gnt_i |=> req_o)
    else dut_error($sformatf("%m: request dropped before its grant"));

  always @(posedge clk_i or negedge rstn_i) begin : credits
    if (!rstn_i) begin
      pending <= 0;
    end else begin
      if (valid_i && pending == 0) dut_error({path, ": data arrived that was not requested"});
      if (32'(elements) + pending > Depth) begin
        dut_error($sformatf("%s: %0d stored and %0d requested, but only room for %0d", path,
                           elements, pending, Depth));
      end
      pending <= pending + 32'(req_o && gnt_i) - 32'(valid_i && pending != 0);
    end
  end
endmodule

// A source that waits for a FIFO to have room must hold its data.
module udma_hold_checks #(
  parameter int unsigned Width = 32
) (
  input logic             clk_i,
  input logic             rstn_i,
  input logic             clr_i,
  input logic             valid,
  input logic             ready,
  input logic [Width-1:0] data
);
  import udma_tb_pkg::dut_error;

  DataHeld: assert property (
    @(posedge clk_i) disable iff (!rstn_i || clr_i) valid && !ready |=> valid && $stable(data))
    else dut_error($sformatf("%m: data changed or dropped before it was accepted"));
endmodule

// A source that cannot wait loses data if it finds the FIFO full. "reported" is the error flag for
// this, or 0 if there is none.
module udma_overflow_checks (
  input logic clk_i,
  input logic rstn_i,
  input logic valid,
  input logic ready,
  input logic reported
);
  import udma_tb_pkg::dut_error;

  LossReported: assert property (
    @(posedge clk_i) disable iff (!rstn_i) valid && !ready |-> reported)
    else dut_error($sformatf("%m: data lost without an error, the FIFO is full"));

  ReportIsTrue: assert property (
    @(posedge clk_i) disable iff (!rstn_i) reported |-> valid && !ready)
    else dut_error($sformatf("%m: overflow reported, but no data was lost"));
endmodule

// Clock-crossing FIFO: the data comes out complete and in order, and waits until accepted.
module udma_dc_fifo_checks #(
  parameter int unsigned Width = 32,
  parameter int unsigned Depth = 8
) (
  input logic             src_clk_i,
  input logic             src_rstn_i,
  input logic [Width-1:0] src_data_i,
  input logic             src_valid_i,
  input logic             src_ready_o,
  input logic             dst_clk_i,
  input logic             dst_rstn_i,
  input logic [Width-1:0] dst_data_o,
  input logic             dst_valid_o,
  input logic             dst_ready_i
);
  import udma_tb_pkg::dut_error;

  string path;
  initial path = $sformatf("%m");

  logic [Width-1:0] stored [$];

  OutputHeld: assert property (
    @(posedge dst_clk_i) disable iff (!dst_rstn_i)
    dst_valid_o && !dst_ready_i |=> dst_valid_o && $stable(dst_data_o))
    else dut_error($sformatf("%m: output changed or dropped before it was accepted"));

  always @(posedge src_clk_i or negedge src_rstn_i) begin : push
    if (!src_rstn_i) begin
      stored.delete();
    end else if (src_valid_i && src_ready_o) begin
      stored.push_back(src_data_i);
      if (stored.size() > Depth) begin
        dut_error($sformatf("%s: accepted more than %0d words", path, Depth));
      end
    end
  end

  always @(posedge dst_clk_i) begin : pop
    if (dst_rstn_i && dst_valid_o && dst_ready_i) begin
      if (stored.size() == 0) begin
        dut_error({path, ": data came out of an empty FIFO"});
      end else begin
        automatic logic [Width-1:0] expected = stored.pop_front();
        if (dst_data_o != expected) begin
          dut_error($sformatf("%s: got 0x%0h, expected 0x%0h", path, dst_data_o, expected));
        end
      end
    end
  end
endmodule

// ------------------------------------------------------------------------------------------------
// Attach the checks. The expressions refer to signals and parameters of the RTL module named.
// ------------------------------------------------------------------------------------------------
bind udma_arbiter udma_arbiter_checks #(.N(N)) u_arbiter_checks (.*);

bind udma_tx_channels udma_wait_checks #(.N(N_CHANNELS_TX)) u_wait_checks (
  .clk_i, .rstn_i, .req(s_req), .gnt(s_gnt), .l2_req(l2_req_o), .l2_gnt(l2_gnt_i)
);

bind udma_tx_channels udma_tx_channels_checks #(.N(N_CHANNELS_TX)) u_channel_checks (
  .clk_i, .rstn_i,
  .req  ({ext_req_i, lin_req_i}),
  .gnt  ({ext_gnt_o, lin_gnt_o}),
  .valid({ext_valid_o, lin_valid_o}),
  .ready({ext_ready_i, lin_ready_i})
);

bind udma_rx_channels udma_wait_checks #(.N(N_CHANNELS_RX)) u_wait_checks (
  .clk_i, .rstn_i, .req(s_req), .gnt({ext_ch_ready_o, lin_ch_ready_o}),
  .l2_req(l2_req_o), .l2_gnt(l2_gnt_i)
);

bind udma_rx_channels udma_rx_channels_checks #(.N(N_CHANNELS_RX)) u_channel_checks (
  .clk_i, .rstn_i, .req(s_req), .ready({ext_ch_ready_o, lin_ch_ready_o})
);

bind io_tx_fifo udma_tx_fifo_checks #(.Depth(BUFFER_DEPTH)) u_fifo_checks (
  .clk_i, .rstn_i, .clr_i, .req_o, .gnt_i, .valid_i, .ready_o, .elements(s_elements)
);

bind udma_dc_fifo udma_dc_fifo_checks #(.Width(DATA_WIDTH), .Depth(BUFFER_DEPTH))
  u_fifo_checks (.*);

// The I2C software reset forces valid high, so nothing is held then.
bind udma_i2c_control udma_hold_checks #(.Width(8)) u_rx_hold_checks (
  .clk_i, .rstn_i, .clr_i(s_do_rst),
  .valid(data_rx_valid_o), .ready(data_rx_ready_i), .data(data_rx_o)
);

// The UART reports an overflow in its ERROR register.
bind udma_uart_rx udma_overflow_checks u_overflow_checks (
  .clk_i, .rstn_i, .valid(rx_valid_o), .ready(rx_ready_i), .reported(err_overflow_o)
);

// The QSPI receiver stops the SPI clock when the FIFO is full, and has no error to report.
bind udma_spim_ctrl udma_overflow_checks u_overflow_checks (
  .clk_i, .rstn_i, .valid(udma_rx_data_valid_o), .ready(udma_rx_data_ready_i), .reported(1'b0)
);

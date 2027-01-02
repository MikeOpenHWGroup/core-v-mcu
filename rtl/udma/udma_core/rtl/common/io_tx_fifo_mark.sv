// Copyright 2027 Eclipse Foundation
// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

///////////////////////////////////////////////////////////////////////////////
//
// Description: TX fifo with SOF and EOF marking capabilities
//
///////////////////////////////////////////////////////////////////////////////
//
// Authors    : Antonio Pullini (pullinia@iis.ee.ethz.ch)
//
///////////////////////////////////////////////////////////////////////////////

module io_tx_fifo_mark
#(
    parameter DATA_WIDTH = 32,
    parameter BUFFER_DEPTH = 2,
    parameter LOG_BUFFER_DEPTH = $clog2(BUFFER_DEPTH)
)
(
    input  logic                    clk_i,
    input  logic                    rstn_i,

    input  logic                    clr_i,

    output logic                    busy_o,        // data is in flight or in the buffer

    output logic                    req_o,
    input  logic                    gnt_i,
    input  logic                    sof_i,
    input  logic                    eof_i,

    output logic [DATA_WIDTH-1 : 0] data_o,
    output logic                    sof_o,
    output logic                    eof_o,
    output logic                    valid_o,
    input  logic                    ready_i,

    input  logic                    valid_i,
    input  logic [DATA_WIDTH-1 : 0] data_i,
    output logic                    ready_o
);
    localparam FIFO_WIDTH=DATA_WIDTH+2;
    
    logic [LOG_BUFFER_DEPTH:0]      s_elements;    // number of elements in the buffer
    logic [LOG_BUFFER_DEPTH:0]      s_free_ele;    // number of free elements in the buffer
    logic [LOG_BUFFER_DEPTH:0]      r_inflight; 
    logic [BUFFER_DEPTH-1:0]        r_sof;         // marks of the requests in flight, oldest first
    logic [BUFFER_DEPTH-1:0]        r_eof;
    logic [BUFFER_DEPTH-1:0]        s_sof;
    logic [BUFFER_DEPTH-1:0]        s_eof;
    logic                           s_push;        // a request is granted
    logic                           s_pop;         // the data of the oldest request arrives
    logic                           s_stop_req;  
    logic                           s_mark_sof_evt;
    logic                           s_mark_eof_evt;
    logic                           s_mark; 
    logic                           r_issof;

    logic [FIFO_WIDTH-1:0] s_fifoin;
    logic [FIFO_WIDTH-1:0] s_fifoout;

    assign s_fifoin = {s_mark_eof_evt,s_mark_sof_evt,data_i};

    assign data_o = s_fifoout[DATA_WIDTH-1:0];
    assign sof_o  = s_fifoout[FIFO_WIDTH-2];
    assign eof_o  = s_fifoout[FIFO_WIDTH-1];

    io_generic_fifo #(
        .DATA_WIDTH(FIFO_WIDTH),
        .BUFFER_DEPTH(BUFFER_DEPTH),    
        .LOG_BUFFER_DEPTH(LOG_BUFFER_DEPTH)
    ) i_fifo (
        .clk_i(clk_i),
        .rstn_i(rstn_i),

        .clr_i(clr_i),

        .elements_o(s_elements),

        .data_o(s_fifoout),
        .valid_o(valid_o),
        .ready_i(ready_i),

        .valid_i(valid_i),
        .data_i(s_fifoin),
        .ready_o(ready_o)
    );

    assign s_free_ele = BUFFER_DEPTH - s_elements;
    assign s_stop_req = (s_free_ele == r_inflight);

    assign s_push = req_o & gnt_i;
    assign s_pop  = valid_i & ready_o;

    assign s_mark_sof_evt = r_sof[0] & s_pop;
    assign s_mark_eof_evt = r_eof[0] & s_pop;

    // More than one mark can be in flight, so each request keeps its own.
    always_comb
    begin: marks
        s_sof = s_pop ? (r_sof >> 1) : r_sof;
        s_eof = s_pop ? (r_eof >> 1) : r_eof;
        for (int unsigned i = 0; i < BUFFER_DEPTH; i++)
        begin
            if (s_push && (i + 32'(s_pop) == 32'(r_inflight)))
            begin
                s_sof[i] = sof_i;
                s_eof[i] = eof_i;
            end
        end
    end

    assign req_o = ready_o & ~s_stop_req;

    assign busy_o = (r_inflight != 0) | valid_o;

    always_ff @(posedge clk_i, negedge rstn_i)
    begin: elements_sequential
        if (rstn_i == 1'b0)
        begin
            r_inflight <= 0;
            r_sof      <= '0;
            r_eof      <= '0;
        end
        else
        begin
            r_sof <= s_sof;
            r_eof <= s_eof;

            if(req_o && gnt_i)
            begin
                if (~valid_i || ~ready_o)
                    r_inflight <= r_inflight + 1;
            end
            else if (valid_i && ready_o)
                r_inflight <= r_inflight - 1;
        end
    end


endmodule

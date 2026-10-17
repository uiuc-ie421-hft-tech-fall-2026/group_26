// OoO cache hierarchy behind the in-order imem/dmem contracts.
module memory_subsystem
import params::*;
import cache_types::*;
(
    input  logic        clk,
    input  logic        rst,

    // Processor imem
    input  logic [31:0] imem_addr,
    input  logic [3:0]  imem_rmask,
    output logic [31:0] imem_rdata,
    output logic        imem_resp,

    // Processor dmem
    input  logic [31:0] dmem_addr,
    input  logic [3:0]  dmem_rmask,
    input  logic [3:0]  dmem_wmask,
    input  logic [31:0] dmem_wdata,
    output logic [31:0] dmem_rdata,
    output logic        dmem_resp,

    // DRAM (burst, 64-bit)
    output logic [31:0] dram_addr,
    output logic        dram_read,
    output logic        dram_write,
    output logic [63:0] dram_wdata,
    input  logic        dram_ready,
    input  logic [31:0] dram_raddr,
    input  logic [63:0] dram_rdata,
    input  logic        dram_rvalid
);
    // I-cache UFP
    logic [31:0] ic_ufp_addr;
    logic        ic_ufp_read;
    logic [31:0] ic_ufp_rdata;
    logic        ic_ufp_resp;
    logic        ic_ufp_busy;
    logic        ic_ufp_interrupt;

    // D-cache UFP
    logic [31:0]  dc_ufp_addr;
    logic         dc_ufp_read;
    logic [3:0]   dc_ufp_wmask;
    logic         dc_ufp_pload;
    logic [31:0]  dc_ufp_wdata;
    logic [255:0] dc_ufp_rdata;
    logic         dc_ufp_resp;
    logic         dc_ufp_acc;
    logic [31:0]  dc_ufp_raddr;

    // Cache DFP / arbiter
    logic [31:0]  icache_addr;
    logic         icache_read;
    logic         icache_prio;
    logic         icache_acc;

    logic [31:0]  dcache_addr;
    logic         dcache_read;
    logic         dcache_write;
    logic [255:0] dcache_wdata;
    logic         dcache_acc;
    logic         dram_dcache_match;

    logic [31:0]  adapter_addr;
    logic         adapter_read;
    logic         adapter_write;
    logic [255:0] adapter_wdata;
    logic         adapter_acc;
    logic         adapter_resp;
    logic [31:0]  adapter_raddr;
    logic [255:0] adapter_rdata;

    logic         cachebus_resp;
    logic [255:0] cachebus_rdata;
    logic [31:0]  cachebus_raddr;

    icache_adapter icache_adapter_i (
        .clk(clk),
        .rst(rst),
        .imem_addr(imem_addr),
        .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata),
        .imem_resp(imem_resp),
        .ufp_addr(ic_ufp_addr),
        .ufp_read(ic_ufp_read),
        .ufp_rdata(ic_ufp_rdata),
        .ufp_resp(ic_ufp_resp),
        .ufp_busy(ic_ufp_busy),
        .ufp_interrupt(ic_ufp_interrupt)
    );

    dcache_adapter dcache_adapter_i (
        .clk(clk),
        .rst(rst),
        .dmem_addr(dmem_addr),
        .dmem_rmask(dmem_rmask),
        .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata),
        .dmem_rdata(dmem_rdata),
        .dmem_resp(dmem_resp),
        .ufp_addr(dc_ufp_addr),
        .ufp_read(dc_ufp_read),
        .ufp_wmask(dc_ufp_wmask),
        .ufp_pload(dc_ufp_pload),
        .ufp_wdata(dc_ufp_wdata),
        .ufp_rdata(dc_ufp_rdata),
        .ufp_resp(dc_ufp_resp),
        .ufp_acc(dc_ufp_acc),
        .ufp_raddr(dc_ufp_raddr)
    );

    cache_adapter_nb #(
        .UFP_DATA_WIDTH(256),
        .DRAM_DATA_WIDTH(64)
    ) cache_adapter_nb_inst (
        .clk(clk),
        .rst(rst),
        .ufp_addr(adapter_addr),
        .ufp_read(adapter_read),
        .ufp_write(adapter_write),
        .ufp_wdata(adapter_wdata),
        .ufp_acc(adapter_acc),
        .ufp_resp(adapter_resp),
        .ufp_raddr(adapter_raddr),
        .ufp_rdata(adapter_rdata),
        .dram_addr(dram_addr),
        .dram_read(dram_read),
        .dram_write(dram_write),
        .dram_wdata(dram_wdata),
        .dram_ready(dram_ready),
        .dram_raddr(dram_raddr),
        .dram_rdata(dram_rdata),
        .dram_rvalid(dram_rvalid)
    );

    cache_arbiter arbiter_inst (
        .clk(clk),
        .rst(rst),
        .dfp_addr(adapter_addr),
        .dfp_read(adapter_read),
        .dfp_write(adapter_write),
        .dfp_wdata(adapter_wdata),
        .dfp_acc(adapter_acc),
        .dfp_resp(adapter_resp),
        .dfp_raddr(adapter_raddr),
        .dfp_rdata(adapter_rdata),
        .icache_addr(icache_addr),
        .icache_read(icache_read),
        .icache_prio(icache_prio),
        .icache_acc(icache_acc),
        .dcache_addr(dcache_addr),
        .dcache_read(dcache_read),
        .dcache_write(dcache_write),
        .dcache_wdata(dcache_wdata),
        .dcache_acc(dcache_acc),
        .ufp_resp(cachebus_resp),
        .ufp_rdata(cachebus_rdata),
        .ufp_raddr(cachebus_raddr)
    );

    cache_ro_dm_prf_nb #(
        .LINE_SIZE(CACHE_LINE_SIZE),
        .UFP_LINE_SIZE(32),
        .SET_NUM_LOG2(ICACHE_SET_NUM_LOG2)
    ) icache_inst (
        .clk(clk),
        .rst(rst),
        .ufp_addr(ic_ufp_addr),
        .ufp_read(ic_ufp_read),
        .ufp_rdata(ic_ufp_rdata),
        .ufp_resp(ic_ufp_resp),
        .ufp_busy(ic_ufp_busy),
        .ufp_interrupt(ic_ufp_interrupt),
        .dfp_addr(icache_addr),
        .dfp_read(icache_read),
        .dfp_acc(icache_acc),
        .dfp_prio(icache_prio),
        .dfp_rdata(cachebus_rdata),
        .dfp_resp(cachebus_resp),
        .dfp_raddr(cachebus_raddr),
        .dfp_dcache_match(dram_dcache_match)
    );

    cache_nb_npp_4a dcache_inst (
        .clk(clk),
        .rst(rst),
        .ufp_addr(dc_ufp_addr),
        .ufp_read(dc_ufp_read),
        .ufp_wmask(dc_ufp_wmask),
        .ufp_pload(dc_ufp_pload),
        .ufp_rdata(dc_ufp_rdata),
        .ufp_wdata(dc_ufp_wdata),
        .ufp_resp(dc_ufp_resp),
        .ufp_acc(dc_ufp_acc),
        .ufp_raddr(dc_ufp_raddr),
        .dfp_addr(dcache_addr),
        .dfp_read(dcache_read),
        .dfp_write(dcache_write),
        .dfp_rdata(cachebus_rdata),
        .dfp_wdata(dcache_wdata),
        .dfp_resp(cachebus_resp),
        .dcache_raddr(cachebus_raddr),
        .dfp_acc(dcache_acc),
        .dfp_dcache_match(dram_dcache_match)
    );
endmodule

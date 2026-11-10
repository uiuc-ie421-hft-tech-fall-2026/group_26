class cpu_store extends uvm_sequence_item;
    `uvm_object_utils(cpu_store)
    logic [31:0] addr, data;
    logic [3:0] mask;

    function new(string name = "cpu_store");
        super.new(name);
    endfunction
endclass

class cpu_monitor extends uvm_monitor;
    `uvm_component_utils(cpu_monitor)
    virtual cpu_if vif;
    uvm_analysis_port #(cpu_store) stores;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        stores = new("stores", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual cpu_if)::get(this, "", "vif", vif))
            `uvm_fatal("NOVIF", "cpu_if was not configured")
    endfunction

    task run_phase(uvm_phase phase);
        forever begin
            @(vif.monitor_cb);
            if (vif.monitor_cb.rst === 1'b0 &&
                vif.monitor_cb.dmem_resp === 1'b1 &&
                (|vif.monitor_cb.dmem_wmask) === 1'b1) begin
                cpu_store item = cpu_store::type_id::create("item");
                item.addr = vif.monitor_cb.dmem_addr;
                item.data = vif.monitor_cb.dmem_wdata;
                item.mask = vif.monitor_cb.dmem_wmask;
                stores.write(item);
            end
        end
    endtask
endclass

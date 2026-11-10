class cpu_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(cpu_scoreboard)
    uvm_analysis_imp #(cpu_store, cpu_scoreboard) stores;
    int unsigned store_count;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        stores = new("stores", this);
    endfunction

    function void write(cpu_store item);
        store_count++;
        if (item.addr !== 32'h0 || item.mask !== 4'hf ||
            item.data !== 32'd10000)
            `uvm_error("STORE", $sformatf(
                "Expected full-word price store 10000 at 0; got addr=%h mask=%h data=%h",
                item.addr, item.mask, item.data))
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (store_count != 1)
            `uvm_error("COUNT", $sformatf("Expected one store, observed %0d", store_count))
    endfunction
endclass

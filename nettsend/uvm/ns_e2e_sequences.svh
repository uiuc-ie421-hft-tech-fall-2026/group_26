class ns_e2e_smoke_sequence extends uvm_sequence #(ns_e2e_item);
    `uvm_object_utils(ns_e2e_smoke_sequence)
    int unsigned seed=1;
    function new(string name="ns_e2e_smoke_sequence");super.new(name);endfunction
    task body();
        ns_e2e_item item;
        item=ns_e2e_item::type_id::create("two_add_orders");start_item(item);item.make_data(seed);finish_item(item);
        item=ns_e2e_item::type_id::create("session_end");start_item(item);item.make_end();finish_item(item);
    endtask
endclass

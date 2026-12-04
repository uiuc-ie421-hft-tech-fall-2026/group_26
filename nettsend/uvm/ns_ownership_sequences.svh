class ns_owner_random_sequence extends uvm_sequence #(ns_owner_frame_item);
    `uvm_object_utils(ns_owner_random_sequence)
    int unsigned frame_count = 20;
    int unsigned seed = 1;
    function new(string name = "ns_owner_random_sequence"); super.new(name); endfunction

    task body();
        ns_owner_frame_item item;
        for (int unsigned n = 0; n < frame_count; n++) begin
            item = ns_owner_frame_item::type_id::create($sformatf("frame_%0d", n));
            start_item(item);
            item.choose(seed ^ (32'h9e37_79b9 * (n + 1)));
            finish_item(item);
        end
    endtask
endclass

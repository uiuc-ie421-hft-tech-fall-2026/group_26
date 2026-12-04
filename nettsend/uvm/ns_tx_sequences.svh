class ns_tx_stream_sequence extends uvm_sequence #(ns_tx_item);
    `uvm_object_utils(ns_tx_stream_sequence)
    int unsigned seed = 1;
    function new(string name="ns_tx_stream_sequence"); super.new(name); endfunction
    task automatic send_one(int unsigned index, ns_tx_kind_t kind);
        ns_tx_item item;
        item=ns_tx_item::type_id::create($sformatf("send_%0d",index));
        start_item(item); item.choose(seed,index,kind); finish_item(item);
    endtask
    task body();
        send_one(0,TX_DISARMED);
        for(int unsigned i=0;i<8;i++) send_one(i+1,TX_ACCEPT);
        send_one(10,TX_LIMIT);
        send_one(11,TX_DUPLICATE);
    endtask
endclass

_u55c_exit_mailbox = _packet_image - 4;
ASSERT(_ebss <= _u55c_exit_mailbox, "DTCM sections overlap the U55C exit mailbox")

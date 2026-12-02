/*
Contributors: Preston Hang
*/
import gasket_pkg::*;

interface arbiter_if;

    logic req;
    logic done;
    tlp_packet_128b_u packet;


    modport fsm (
        input   done,
        output  req, packet
    );

    modport arbiter (
        input   req, packet,
        output  done
    );

endinterface
////////////////////////////////////////////////////////////////////////////////
//
//       This confidential and proprietary software may be used only
//     as authorized by a licensing agreement from Synopsys Inc.
//     In the event of publication, the following notice is applicable:
//
//                    (C) COPYRIGHT 2002 - 2024 SYNOPSYS INC.
//                           ALL RIGHTS RESERVED
//
//       The entire notice above must be reproduced on all authorized
//     copies.
//
// VERSION:   Verilog Simulation Model for DW_mult_seq
//
// DesignWare_version: f13406f3
// DesignWare_release: W-2024.09-DWBB_202409.0
//
////////////////////////////////////////////////////////////////////////////////

//------------------------------------------------------------------------------
//
//ABSTRACT:  Sequential Multiplier 
// Uses modeling functions from DW_Foundation.
//
//MODIFIED:
// 2/26/16 LMSU Updated to use blocking and non-blocking assigments in
//              the correct way
// 8/06/15 RJK Update to support VCS-NLP
// 2/06/15 RJK  Updated input change monitor for input_mode=0 configurations to better
//             inform designers of severity of protocol violations (STAR 9000851903)
// 5/20/14 RJK  Extended corruption of output until next start for configurations
//             with input_mode = 0 (STAR 9000741261)
// 9/25/12 RJK  Corrected data corruption detection to catch input changes
//             during the first cycle of calculation (related to STAR 9000505348)
// 1/5/12 RJK Change behavior when inputs change during calculation with
//          input_mode = 0 to corrupt output (STAR 9000505348)
// 01/25/24 Enhancement STAR 5094048
//          Avoid error message in xprop simulation. The change happened
//          in the file detect_seq_math_corruption.h
//
//------------------------------------------------------------------------------

module DW_mult_seq ( clk, rst_n, hold, start, a,  b, complete, product);


// parameters 

  parameter  integer a_width     = 3; 
  parameter  integer b_width     = 3;
  parameter  integer tc_mode     = 0;
  parameter  integer num_cyc     = 3;
  parameter  integer rst_mode    = 0;
  parameter  integer input_mode  = 1;
  parameter  integer output_mode = 1;
  parameter  integer early_start = 0;
 
//-----------------------------------------------------------------------------

// ports 
  input clk, rst_n;
  input hold, start;
  input [a_width-1:0] a;
  input [b_width-1:0] b;

  output complete;
  output [a_width+b_width-1:0] product;

//-----------------------------------------------------------------------------
// synopsys translate_off

localparam signed [31:0] CYC_CONT = (input_mode==1 & output_mode==1 & early_start==0)? 3 :
                                    (input_mode==early_start & output_mode==0)? 1 : 2;

//-------------------Integers-----------------------
  integer count;
  integer next_count;
 

//-----------------------------------------------------------------------------
// wire and registers 

  wire clk, rst_n;
  wire hold, start;
  wire [a_width-1:0] a;
  wire [b_width-1:0] b;
  wire complete;
  wire [a_width+b_width-1:0] product;

  wire [a_width+b_width-1:0] temp_product;
  reg [a_width+b_width-1:0] ext_product;
  reg [a_width+b_width-1:0] next_product;
  wire [a_width+b_width-2:0] long_temp1,long_temp2;
  reg [a_width-1:0]   in1;
  reg [b_width-1:0]   in2;
  reg [a_width-1:0]   next_in1;
  reg [b_width-1:0]   next_in2;
 
  wire [a_width-1:0]   temp_a;
  wire [b_width-1:0]   temp_b;

  wire start_n;
  wire hold_n;
  reg ext_complete;
  reg next_complete;
 


//-----------------------------------------------------------------------------
  
  
 
  initial begin : parameter_check
    integer param_err_flg;

    param_err_flg = 0;
    
    
    if (b_width < 3) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter b_width (lower bound: 3)",
	b_width );
    end
    
    if ( (a_width < 3) || (a_width > b_width) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter a_width (legal range: 3 to b_width)",
	a_width );
    end
    
    if ( (num_cyc < 3) || (num_cyc > a_width) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter num_cyc (legal range: 3 to a_width)",
	num_cyc );
    end
    
    if ( (tc_mode < 0) || (tc_mode > 1) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter tc_mode (legal range: 0 to 1)",
	tc_mode );
    end
    
    if ( (rst_mode < 0) || (rst_mode > 1) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter rst_mode (legal range: 0 to 1)",
	rst_mode );
    end
    
    if ( (input_mode < 0) || (input_mode > 1) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter input_mode (legal range: 0 to 1)",
	input_mode );
    end
    
    if ( (output_mode < 0) || (output_mode > 1) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter output_mode (legal range: 0 to 1)",
	output_mode );
    end
    
    if ( (early_start < 0) || (early_start > 1) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m :\n  Invalid value (%d) for parameter early_start (legal range: 0 to 1)",
	early_start );
    end
    
    if ( (input_mode===0 && early_start===1) ) begin
      param_err_flg = 1;
      $display(
	"ERROR: %m : Invalid parameter combination: when input_mode=0, early_start=1 is not possible" );
    end

  
    if ( param_err_flg == 1) begin
      $display(
        "%m :\n  Simulation halted due to invalid parameter value(s)");
      $finish;
    end

  end // parameter_check 


//------------------------------------------------------------------------------

  assign start_n      = ~start;
  assign complete     = ext_complete & start_n;

  assign temp_a       = (in1[a_width-1])? (~in1 + 1'b1) : in1;
  assign temp_b       = (in2[b_width-1])? (~in2 + 1'b1) : in2;
  assign long_temp1   = temp_a*temp_b;
  assign long_temp2   = ~(long_temp1 - 1'b1);
  assign temp_product = (tc_mode)? (((in1[a_width-1] ^ in2[b_width-1]) && (|long_temp1))?
                                {1'b1,long_temp2} : {1'b0,long_temp1}) : in1*in2;

// Begin combinational next state assignments
  always @ (start or hold or a or b or count or in1 or in2 or
            temp_product or ext_product or ext_complete) begin
    if (start === 1'b1) begin                     // Start operation
      next_in1      = a;
      next_in2      = b;
      next_count    = 0;
      next_complete = 1'b0;
      next_product  = {a_width+b_width{1'bX}};
    end else if (start === 1'b0) begin            // Normal operation
      if (hold === 1'b0) begin
        if (count >= (num_cyc+CYC_CONT-4)) begin
          next_in1      = in1;
          next_in2      = in2;
          next_count    = count; 
          next_complete = 1'b1;
          next_product  = temp_product;
        end else if (count === -1) begin
          next_in1      = {a_width{1'bX}};
          next_in2      = {b_width{1'bX}};
          next_count    = -1; 
          next_complete = 1'bX;
          next_product  = {a_width+b_width{1'bX}};
        end else begin
          next_in1      = in1;
          next_in2      = in2;
          next_count    = count+1; 
          next_complete = 1'b0;
          next_product  = {a_width+b_width{1'bX}};
        end
      end else if (hold === 1'b1) begin           // Hold operation
        next_in1      = in1;
        next_in2      = in2;
        next_count    = count; 
        next_complete = ext_complete;
        next_product  = ext_product;
      end else begin                              // hold == x
        next_in1      = {a_width{1'bX}};
        next_in2      = {b_width{1'bX}};
        next_count    = -1;
        next_complete = 1'bX;
        next_product  = {a_width+b_width{1'bX}};
      end
    end else begin                                // start == x
      next_in1      = {a_width{1'bX}};
      next_in2      = {b_width{1'bX}};
      next_count    = -1;
      next_complete = 1'bX;
      next_product  = {a_width+b_width{1'bX}};
    end
  end
// end combinational next state assignments

generate
  if (rst_mode == 0) begin : GEN_RM_EQ_0

  // Begin sequential assignments
    always @ ( posedge clk or negedge rst_n ) begin: ar_register_PROC
      if (rst_n === 1'b0) begin                   // initialize everything asyn reset
        count        <= 0;
        in1          <= 0;
        in2          <= 0;
        ext_product  <= 0;
        ext_complete <= 0;
      end else if (rst_n === 1'b1) begin          // rst_n == 1
        count        <= next_count;
        in1          <= next_in1;
        in2          <= next_in2;
        ext_product  <= next_product;
        ext_complete <= next_complete & start_n;
      end else begin                              // rst_n == X
        in1          <= {a_width{1'bX}};
        in2          <= {b_width{1'bX}};
        count        <= -1;
        ext_product  <= {a_width+b_width{1'bX}};
        ext_complete <= 1'bX;
      end 
   end // ar_register_PROC

  end else  begin : GEN_RM_NE_0

  // Begin sequential assignments
    always @ ( posedge clk ) begin: sr_register_PROC 
      if (rst_n === 1'b0) begin                   // initialize everything asyn reset
        count        <= 0;
        in1          <= 0;
        in2          <= 0;
        ext_product  <= 0;
        ext_complete <= 0;
      end else if (rst_n === 1'b1) begin          // rst_n == 1
        count        <= next_count;
        in1          <= next_in1;
        in2          <= next_in2;
        ext_product  <= next_product;
        ext_complete <= next_complete & start_n;
      end else begin                              // rst_n == X
        in1          <= {a_width{1'bX}};
        in2          <= {b_width{1'bX}};
        count        <= -1;
        ext_product  <= {a_width+b_width{1'bX}};
        ext_complete <= 1'bX;
      end 
   end // ar_register_PROC

  end
endgenerate

  wire corrupt_data;

generate
  if (input_mode == 0) begin : GEN_IM_EQ_0

    localparam [0:0] NO_OUT_REG = (output_mode == 0)? 1'b1 : 1'b0;
    reg [a_width-1:0] ina_hist;
    reg [b_width-1:0] inb_hist;
    wire next_corrupt_data;
    reg  corrupt_data_int;
    wire data_input_activity;
    reg  init_complete;
    wire next_alert1;
    integer change_count;

    assign next_alert1 = next_corrupt_data & rst_n & init_complete &
                                    ~start & ~complete;

    if (rst_mode == 0) begin : GEN_A_RM_EQ_0
      always @ (posedge clk or negedge rst_n) begin : ar_hist_regs_PROC
	if (rst_n === 1'b0) begin
	    ina_hist        <= a;
	    inb_hist        <= b;
	    change_count    <= 0;

	  init_complete   <= 1'b0;
	  corrupt_data_int <= 1'b0;
	end else begin
	  if ( rst_n === 1'b1) begin
	    if ((hold != 1'b1) || (start == 1'b1)) begin
	      ina_hist        <= a;
	      inb_hist        <= b;
	      change_count    <= (start == 1'b1)? 0 :
	                         (next_alert1 == 1'b1)? change_count + 1 : change_count;
	    end

	    init_complete   <= init_complete | start;
	    corrupt_data_int<= next_corrupt_data | (corrupt_data_int & ~start);
	  end else begin
	    ina_hist        <= {a_width{1'bx}};
	    inb_hist        <= {b_width{1'bx}};
	    change_count    <= -1;
	    init_complete   <= 1'bx;
	    corrupt_data_int <= 1'bX;
	  end
	end
      end
    end else begin : GEN_A_RM_NE_0
      always @ (posedge clk) begin : sr_hist_regs_PROC
	if (rst_n === 1'b0) begin
	    ina_hist        <= a;
	    inb_hist        <= b;
	    change_count    <= 0;
	  init_complete   <= 1'b0;
	  corrupt_data_int <= 1'b0;
	end else begin
	  if ( rst_n === 1'b1) begin
	    if ((hold != 1'b1) || (start == 1'b1)) begin
	      ina_hist        <= a;
	      inb_hist        <= b;
	      change_count    <= (start == 1'b1)? 0 :
	                         (next_alert1 == 1'b1)? change_count + 1 : change_count;
	    end

	    init_complete   <= init_complete | start;
	    corrupt_data_int<= next_corrupt_data | (corrupt_data_int & ~start);
	  end else begin
	    ina_hist        <= {a_width{1'bx}};
	    inb_hist        <= {b_width{1'bx}};
	    init_complete    <= 1'bx;
	    corrupt_data_int <= 1'bX;
	    change_count     <= -1;
	  end
	end
      end
    end // GEN_A_RM_NE_0

    assign data_input_activity =  (((a !== ina_hist)?1'b1:1'b0) |
				 ((b !== inb_hist)?1'b1:1'b0)) & rst_n;

    assign next_corrupt_data = (NO_OUT_REG | ~complete) &
                              (data_input_activity & ~start &
					~hold & init_complete);

`ifdef UPF_POWER_AWARE
  `protected
5E=+0Uc]F:a-QD+=D#N2?.(PQ0Xd#AJ13]</,FSPSYW^2=TPSY-+3)(>,F_eKOdc
,aDFg>\6T(OZ=F)RXH5WY5^>,_e/1af3_d)_fR\>;HG9LW\ZUCFZ(A=^.)2]P1-?
aFB?fFDSK<P=2^IY.N8J@FFS:D)77(cD?@AVH;Sg-YJK]VF]IB^=@.;.RM]0=>AL
+B12&:,4Kg-F[U#bZ</9H&TPU9&@6[-2aAbN8-E5G@KId-JMR9#D9;dT?\1=+M#.
7-HHEUI?V).PEDf[E_,\WfE.SEE3L0IJ,a?;(Hb>BX3DE;:WW)>Z\\)^K26]C_]b
aN^X3+FfYPc6=R_:P,-aJJD?QWdL1U,RKEVAHPW#c]S>##C@37B_@@+,3.T-MdGA
GD68&bRIM3HA+1^?8>JV\U>VG>S9e8M2LbHffY<_9\T14G6fG8]+A8P#JcEA\@ZI
AV\J5:&af+D2IB8_3e)^6.a3fS0H-Y/1Y,&N5>^R<8[H815BTgdD2\V;:20K9(_0
UBMXTQ]bb6TSJ>^::YP@.(:SXRT)XG7RC//Y&GTf@<N+A)S.1+M7QVKAcBL8H<g9
E^6f<-IFV^;T<1@2D,7XK/513df@aAcE0CMVPO[6\8bC@2,?QO<I-L.LMM4Zg0b8
57[^I#QV-d0P,f]f)eS5[[=^CA?S[:^[#74WcA6V,T-E-ba1J765O6EUHe2_G.E(
8Oe0RQ3V:[?8?GVCJ1W=f+UdUZ/2URT8;OcfH5MPE++T>eDCS\Q)AU>TA_cNUM_E
MUB[T4LT-@OXH5.PP:C8(>)-,.F?eD>I+79-4-XF[f@CW6Y&OR;SCKf5KEdO-,1:
+gb5e;e^]QcY9]#]V1I_]JHb5P:QQRFG/&,#Z-6^R]+UDcb.BXM?HgNB1CU\+L9J
(:O[UGN^1OUE3B/YC#4]\^C3aEK-d_/PN:=bVJHXBPGX+G^BX;\aKCZ622Ne._DH
3I#,cO+eQcSG2:POdP:?EeQ?b:INY;I1cRG48Z9:RM?0H1@55dKb._2-,_P3@)dG
J1g)X=8@?)3@Xe?8P[>+#\dPaZ,T:,9YYf^Y>J_QKWOG^BL(6O<7[CIDc:N3/]X&
;,aBaZ5?S:gg?GLT5fM])2]gM&H#fJ-\fB_&L?MQcP;M_]/cfD=_-c-Ja7YJC.2Y
\](YWM]S7L82eFbK@5)1G.,X6-BM\?11.aK-_).bB_@6,H-I6;M2OEIL&G/_HcTg
^5Q=ZHK^a7KGQF8UG#bQH27Z@[fB0LCe>CZ.TX?XN4):SfMR(<=X90QPR32?2)D)
RUMd<8FaI3(54fWfU,/M]4#RD>(=FM6GUcP+c)-._1eZV:&K5dL#d?e\9-&JC;EP
_R(L>^Y,7b[CJRaK<0C;U./cCR5d86C52--:@9I/1@0<W&TeE;>FUR/^[L2<B\A@
9U149KHLC@^A[Ra)aVR?R-=fV2_=eVQ?G6WE>6:YO_:+@>IM(N]MJ.RG\/KD93_V
;V?#]^Vb=7:-=abOD+..e,bE<2Z?bD]BM1LEV4.?UPMd(c5W&NeR&KIJEUa(fWa:
F<W,=&L=YHZV/\]#ZCBTOF/c)W57YXgY&R?Vg4Y\cU+@KN>D/+.)c,FFD2a=3R]@
_LZ4:MB-aCH/=-11HU?Ra?dddSH+]E8Z9J5,-,_DG(:BgS_egFYWZ4AK-XF8a(?X
Hc4;[9_WJd)1MEK2VCN--E85g]J.-c+Q[Q<0f[.+\N8+RA-YS1G/3M#-/B:gMAJ]
515J6-GAU=;4211]1Y7d&e-47UKQ]-VWGTJ=D?R?];_>4N=d8Z6Y?6[c-fc.;f>U
T+Y5P3cg@;-0TcN,/W8P84Z]F6JY_9d8g\WGPNbS-7<5>]eeINUH;YS,Q3UK1D^O
RdWU>F&X5&0YWJ3fbIKHaN&/KZ;0/b43I__7c+(46<Zc)VP+S->;RWROCVD(=K3T
/7SZTbZL&bCe,K6@-.]==EZWY>9fUA.29X74@31g+Ib:;U:Z_;NHEWWHdg3_S@)4
[T=11[S>,+U/dg_Q=.5UHfF)d^2&[_SKXVS^Z;;C/EdE9<]Nf=U<D#WAYT\DMJ+E
<<\+@52M+0T)ZPLbS01HcXTeI:d,5&4=Me,TAJ//U,a<SH6d\bESG6V5YR@OgA]_
K,E,SZ6VY[/9H@e5FNQ=]<3N?4TGTB7GgAD\0e^U#c\;J_P&.+0^5L2;F+C&TO2N
Ra=)26JaZLQ+>]aQWI6S6J@B[8bH0[K4<?(>8A:RKU+ZT1aHf&+G>I1;?&GO(0SY
G\5^#<9fW@gWT;@2/13=;#X)I-RQK[;N(bRb-4\)d[-b(0d8,TJRa:bL,4P9_\J,
U+89P97NH/@[_J<_=GY-G,E^?1B:,,8JCP3PY96fV_<>+_cM=986_.\P_)eD]-[[
1Y?,#OWae-1V\4UPQX55YI[;(6NJP-V-T&C;D^Pe(C13OG8@TH+:C>?b82=^PE)2
^OJA<90_TdY\aE#NVAb#Sd[;X5PUXeJ)9::E>6I.9S^28^Bc<<@1W<g2#>TE7\OL
@YPTS[Z+,f=V4MVC6cN9JR&]Z(VNEA/7H0baKQgJ:[J5IO[+XEY<>XL[_5UYM45b
1-:C\Y?b0J]G8Z;a#/,IHAJR?.(aI?T6F30#IA2Pb-K+6B>DAcCP0aB_M/#X[HH/
I>b+VXB#g\NTV2;\M/L_8<JR1$
`endprotected

`else
    always @ (posedge clk) begin : corrupt_alert_PROC
      integer updated_count;

      updated_count = change_count;

      if (next_alert1 == 1'b1) begin
`ifndef DW_SUPPRESS_WARN
          $display ("WARNING: %m:\n at time = %0t: Operand input change on DW_mult_seq during calculation (configured without an input register) will cause corrupted results if operation is allowed to complete.", $time);
`endif
	updated_count = updated_count + 1;
      end

      if (((rst_n & init_complete & ~start & ~complete & next_complete) === 1'b1) &&
          (updated_count > 0)) begin
	$display(" ");
	$display("############################################################");
	$display("############################################################");
	$display("##");
	$display("## Error!! : from %m");
	$display("##");
	$display("##    This instance of DW_mult_seq has encountered %0d change(s)", updated_count);
	$display("##    on operand input(s) after starting the calculation.");
	$display("##    The instance is configured with no input register.");
	$display("##    So, the result of the operation was corrupted.  This");
	$display("##    message is generated at the point of completion of");
	$display("##    the operation (at time %0d), separate warning(s) were", $time );
`ifndef DW_SUPPRESS_WARN
	$display("##    generated earlier during calculation.");
`else
	$display("##    suppressed earlier during calculation.");
`endif
	$display("##");
	$display("############################################################");
	$display("############################################################");
	$display(" ");
      end
    end
`endif

    assign corrupt_data = corrupt_data_int;

  if (output_mode == 0) begin : GEN_OM_EQ_0
    reg  alert2_issued;
    wire next_alert2;

    assign next_alert2 = next_corrupt_data & rst_n & init_complete &
                                     ~start & complete & ~alert2_issued;

`ifdef UPF_POWER_AWARE
  `protected
5@=9O3\IG\VIgAV40&GEe1]KI)a09<&/2SFeGP,a8K:-L@Sf6/<^.)2@623_PM<T
EE5C7J+TXL/V^7[7332T4f_JFfB<5#g1G5TT8L(P3Y8KKBEIA[:(]ZS;OaP)NTeN
O[.VCPNc/C@GGDUJ+]UgGUN?/4g^D:SZ;=_.;5<;=PELP5C,,FTHOL/&UHa(&W9B
V9RO<ZHY]4=4:&1K44c8;7Nf&,-;:B<.K:;O][HX9S&?P^ZSFL8CHd9MgEHTF@)2
BH\W_B.QMY?GGTcfeMega=W&7Mg2SXFH;C@f>39Y5f+>PUL&c4_Jd[a44;5U?7D?
VGU10BXY)@R\WP)KE4aD(bD5?YDHc,:Y894[I4V8E@6@?R,E.N2:^aXWL=5_\)?-
f,H]>:#=T2,GKUKF)Daa(Hc-U4CYSIHFf>373+e]R9fe57#;U>/Y9)?aZI6M\>BD
GDe(bZ8fdFEZaHTb+,d_/4+geg9d.(BU/OPK,^G45H[4/-CeN=76(UbedY8HQeF4
B0.5>I>3ScOgaUZCZ-PXI)I?NCd6AJ:CA-CT()<(HFRQ2=UVfbOS^:>EC95UNMeH
..RY@]Ed7E=QNgO)+4D?Z^#@2+3/ZCe&#4+dJ-7Vf?U;_;XLV=#8QZQ]6=GE&F)-
,M;J>62.faN=f,+OP:9@PdA2VgfUVSf]>$
`endprotected

`else
  `ifndef DW_SUPPRESS_WARN
    always @ (posedge clk) begin : corrupt_alert2_PROC
      if (next_alert2 == 1'b1) begin
        $display( "## Warning from %m: DW_mult_seq operand input change near %0d causes output to no longer retain result of previous operation.", $time);
      end
    end
  `endif
`endif

    if (rst_mode == 0) begin : GEN_AI_REG_AR
      always @ (posedge clk or negedge rst_n) begin : ar_alrt2_reg_PROC
        if (rst_n == 1'b0) alert2_issued <= 1'b0;

	  else alert2_issued <= ~start & (alert2_issued | next_alert2);
      end
    end else begin : GEN_AI_REG_SR
      always @ (posedge clk) begin : sr_alrt2_reg_PROC
        if (rst_n == 1'b0) alert2_issued <= 1'b0;

	  else alert2_issued <= ~start & (alert2_issued | next_alert2);
      end
    end

  end  // GEN_OM_EQ_0

  // GEN_IM_EQ_0
  end else begin : GEN_IM_NE_0
    assign corrupt_data = 1'b0;
  end // GEN_IM_NE_0
endgenerate

  assign product      = ((((input_mode==0)&&(output_mode==0)) || (early_start == 1)) && start == 1'b1) ?
			  {a_width+b_width{1'bX}} :
                          (corrupt_data === 1'b0)? ext_product : {a_width+b_width{1'bX}};


 
`ifndef DW_DISABLE_CLK_MONITOR
`ifndef DW_SUPPRESS_WARN
  always @ (clk) begin : P_monitor_clk 
    if ( (clk !== 1'b0) && (clk !== 1'b1) && ($time > 0) )
      $display ("WARNING: %m:\n at time = %0t: Detected unknown value, %b, on clk input.", $time, clk);
    end // P_monitor_clk 
`endif
`endif
// synopsys translate_on

endmodule





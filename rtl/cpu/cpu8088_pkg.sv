package cpu8088_pkg;

  localparam logic [2:0] R_AX = 3'd0;
  localparam logic [2:0] R_CX = 3'd1;
  localparam logic [2:0] R_DX = 3'd2;
  localparam logic [2:0] R_BX = 3'd3;
  localparam logic [2:0] R_SP = 3'd4;
  localparam logic [2:0] R_BP = 3'd5;
  localparam logic [2:0] R_SI = 3'd6;
  localparam logic [2:0] R_DI = 3'd7;

  localparam logic [1:0] SR_ES = 2'd0;
  localparam logic [1:0] SR_CS = 2'd1;
  localparam logic [1:0] SR_SS = 2'd2;
  localparam logic [1:0] SR_DS = 2'd3;

  localparam int F_CF = 0;
  localparam int F_PF = 2;
  localparam int F_AF = 4;
  localparam int F_ZF = 6;
  localparam int F_SF = 7;
  localparam int F_TF = 8;
  localparam int F_IF = 9;
  localparam int F_DF = 10;
  localparam int F_OF = 11;

  localparam logic [15:0] FLAGS_RESET = 16'hF002;

  typedef enum logic [4:0] {
    ALU_ADD   = 5'd0,
    ALU_OR    = 5'd1,
    ALU_ADC   = 5'd2,
    ALU_SBB   = 5'd3,
    ALU_AND   = 5'd4,
    ALU_SUB   = 5'd5,
    ALU_XOR   = 5'd6,
    ALU_CMP   = 5'd7,
    ALU_ROL   = 5'd8,
    ALU_ROR   = 5'd9,
    ALU_RCL   = 5'd10,
    ALU_RCR   = 5'd11,
    ALU_SHL   = 5'd12,
    ALU_SHR   = 5'd13,
    ALU_SETMO = 5'd14,
    ALU_SAR   = 5'd15,
    ALU_INC   = 5'd16,
    ALU_DEC   = 5'd17,
    ALU_NOT   = 5'd18,
    ALU_NEG   = 5'd19,
    ALU_TEST  = 5'd20,
    ALU_DAA   = 5'd21,
    ALU_DAS   = 5'd22,
    ALU_AAA   = 5'd23,
    ALU_AAS   = 5'd24
  } alu_op_t;

  typedef enum logic [2:0] {
    OP_NONE  = 3'd0,
    OP_RM    = 3'd1,
    OP_REG   = 3'd2,
    OP_ACC   = 3'd3,
    OP_OPREG = 3'd4,
    OP_SREG  = 3'd5,
    OP_IMM   = 3'd6,
    OP_FLAGS = 3'd7
  } opsel_t;

  typedef enum logic [2:0] {
    IMM_NONE = 3'd0,
    IMM_8    = 3'd1,
    IMM_8S   = 3'd2,
    IMM_16   = 3'd3,
    IMM_32   = 3'd4,
    IMM_24   = 3'd5
  } imm_t;

  typedef enum logic [5:0] {
    C_NOP       = 6'd0,
    C_ALU       = 6'd1,
    C_MOV       = 6'd2,
    C_XCHG      = 6'd3,
    C_XCHG_AX   = 6'd4,
    C_LEA       = 6'd5,
    C_LXS       = 6'd6,
    C_PUSH      = 6'd7,
    C_POP       = 6'd8,
    C_JCC       = 6'd9,
    C_JMP_REL   = 6'd10,
    C_JMP_FAR   = 6'd11,
    C_JMP_RM    = 6'd12,
    C_JMP_FARM  = 6'd13,
    C_CALL_REL  = 6'd14,
    C_CALL_RM   = 6'd15,
    C_CALL_FAR  = 6'd16,
    C_CALL_FARM = 6'd17,
    C_RET       = 6'd18,
    C_RETF      = 6'd19,
    C_IRET      = 6'd20,
    C_LOOP      = 6'd21,
    C_JCXZ      = 6'd22,
    C_INT3      = 6'd23,
    C_INT       = 6'd24,
    C_INTO      = 6'd25,
    C_HLT       = 6'd26,
    C_FLAGOP    = 6'd27,
    C_CBW       = 6'd28,
    C_CWD       = 6'd29,
    C_SAHF      = 6'd30,
    C_LAHF      = 6'd31,
    C_SALC      = 6'd32,
    C_XLAT      = 6'd33,
    C_IN        = 6'd34,
    C_OUT       = 6'd35,
    C_SHIFT     = 6'd36,
    C_MULDIV    = 6'd37,
    C_AAM       = 6'd38,
    C_AAD       = 6'd39,
    C_MOVS      = 6'd40,
    C_STOS      = 6'd41,
    C_LODS      = 6'd42,
    C_CMPS      = 6'd43,
    C_SCAS      = 6'd44,
    C_PUSHA     = 6'd45,
    C_POPA      = 6'd46,
    C_BOUND     = 6'd47,
    C_IMUL3     = 6'd48,
    C_INS       = 6'd49,
    C_OUTS      = 6'd50,
    C_ENTER     = 6'd51,
    C_LEAVE     = 6'd52
  } iclass_t;

  typedef struct packed {
    logic    prefix;
    logic    modrm;
    logic    moffs;
    logic    rd_rm;
    logic    w;
    imm_t    imm;
    iclass_t cls;
    alu_op_t alu;
    opsel_t  dst;
    opsel_t  src;
  } decode_t;

  typedef enum logic [3:0] {
    S_NEXT   = 4'd0,
    S_FETCH  = 4'd1,
    S_DECODE = 4'd2,
    S_MODRM  = 4'd3,
    S_MODRM2 = 4'd4,
    S_DISP   = 4'd5,
    S_EA     = 4'd6,
    S_IMM    = 4'd7,
    S_OPER   = 4'd8,
    S_EXEC   = 4'd9,
    S_BUS    = 4'd10,
    S_INTA   = 4'd11,
    S_HALT   = 4'd12
  } state_t;

  localparam logic [3:0] ST_TAIL = 4'd15;

  localparam int DBG_WORDS = 14;

endpackage

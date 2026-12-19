module cpu8088_decode
  import cpu8088_pkg::*;
#(
  parameter bit CPU186 = 1'b0
)(
  input  logic [7:0] opcode,
  input  logic [7:0] modrm,
  output decode_t    d
);
  // decodes opcode and modrm into control signals

  logic [2:0] reg3;

  always_comb begin
    reg3     = modrm[5:3];

    d.prefix = 1'b0;
    d.modrm  = 1'b0;
    d.moffs  = 1'b0;
    d.rd_rm  = 1'b0;
    d.w      = opcode[0];
    d.imm    = IMM_NONE;
    d.cls    = C_NOP;
    d.alu    = ALU_ADD;
    d.dst    = OP_NONE;
    d.src    = OP_NONE;

    casez (opcode)
      8'b00???0??: begin
        d.cls   = C_ALU;
        d.alu   = alu_op_t'({2'b00, opcode[5:3]});
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = opcode[1] ? OP_REG : OP_RM;
        d.src   = opcode[1] ? OP_RM  : OP_REG;
      end

      8'b00???10?: begin
        d.cls   = C_ALU;
        d.alu   = alu_op_t'({2'b00, opcode[5:3]});
        d.dst   = OP_ACC;
        d.src   = OP_IMM;
        d.imm   = opcode[0] ? IMM_16 : IMM_8;
      end

      8'b000??110: begin
        d.cls   = C_PUSH;
        d.src   = OP_SREG;
        d.w     = 1'b1;
      end

      8'b000??111: begin
        d.cls   = C_POP;
        d.dst   = OP_SREG;
        d.w     = 1'b1;
      end

      8'b001??110: begin
        d.prefix = 1'b1;
      end

      8'b001??111: begin
        d.cls   = C_ALU;
        d.dst   = OP_ACC;
        case (opcode[4:3])
          2'b00:   begin d.alu = ALU_DAA; d.w = 1'b0; end
          2'b01:   begin d.alu = ALU_DAS; d.w = 1'b0; end
          2'b10:   begin d.alu = ALU_AAA; d.w = 1'b1; end
          default: begin d.alu = ALU_AAS; d.w = 1'b1; end
        endcase
      end

      8'b0100????: begin
        d.cls   = C_ALU;
        d.alu   = opcode[3] ? ALU_DEC : ALU_INC;
        d.dst   = OP_OPREG;
        d.w     = 1'b1;
      end

      8'b01010???: begin
        d.cls   = C_PUSH;
        d.src   = OP_OPREG;
        d.w     = 1'b1;
      end

      8'b01011???: begin
        d.cls   = C_POP;
        d.dst   = OP_OPREG;
        d.w     = 1'b1;
      end

      8'b011?????: begin
        d.cls   = C_JCC;
        d.imm   = IMM_8S;
        d.w     = 1'b1;
      end

      8'b100000??: begin
        d.cls   = C_ALU;
        d.alu   = alu_op_t'({2'b00, reg3});
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = OP_RM;
        d.src   = OP_IMM;

        case (opcode[1:0])
          2'b01:   d.imm = IMM_16;
          2'b11:   d.imm = IMM_8S;
          default: d.imm = IMM_8;
        endcase
      end

      8'b1000010?: begin
        d.cls   = C_ALU;
        d.alu   = ALU_TEST;
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = OP_RM;
        d.src   = OP_REG;
      end

      8'b1000011?: begin
        d.cls   = C_XCHG;
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
      end
      8'b1000100?: begin
        d.cls   = C_MOV;
        d.modrm = 1'b1;
        d.dst   = OP_RM;
        d.src   = OP_REG;
      end
      8'b1000101?: begin
        d.cls   = C_MOV;
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = OP_REG;
        d.src   = OP_RM;
      end
      8'b10001100: begin
        d.cls   = C_MOV;
        d.modrm = 1'b1;
        d.w     = 1'b1;
        d.dst   = OP_RM;
        d.src   = OP_SREG;
      end

      8'b10001101: begin
        d.cls   = C_LEA;
        d.modrm = 1'b1;
        d.w     = 1'b1;
      end

      8'b10001110: begin
        d.cls   = C_MOV;
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.w     = 1'b1;
        d.dst   = OP_SREG;
        d.src   = OP_RM;
      end

      8'b10001111: begin
        d.cls   = C_POP;
        d.modrm = 1'b1;
        d.w     = 1'b1;
        d.dst   = OP_RM;
      end

      8'b10010???: begin
        d.cls   = C_XCHG_AX;
        d.w     = 1'b1;
      end

      8'b10011000: d.cls = C_CBW;
      8'b10011001: d.cls = C_CWD;
      8'b10011010: begin
        d.cls   = C_CALL_FAR;
        d.imm   = IMM_32;
        d.w     = 1'b1;
      end

      8'b10011011: d.cls = C_NOP;
      8'b10011100: begin
        d.cls   = C_PUSH;
        d.src   = OP_FLAGS;
        d.w     = 1'b1;
      end

      8'b10011101: begin
        d.cls   = C_POP;
        d.dst   = OP_FLAGS;
        d.w     = 1'b1;
      end

      8'b10011110: d.cls = C_SAHF;
      8'b10011111: d.cls = C_LAHF;

      8'b1010000?: begin
        d.cls   = C_MOV;
        d.moffs = 1'b1;
        d.rd_rm = 1'b1;
        d.imm   = IMM_16;
        d.dst   = OP_ACC;
        d.src   = OP_RM;
      end

      8'b1010001?: begin
        d.cls   = C_MOV;
        d.moffs = 1'b1;
        d.imm   = IMM_16;
        d.dst   = OP_RM;
        d.src   = OP_ACC;
      end

      8'b1010010?: d.cls = C_MOVS;
      8'b1010011?: begin
        d.cls   = C_CMPS;
        d.alu   = ALU_CMP;
      end

      8'b1010100?: begin
        d.cls   = C_ALU;
        d.alu   = ALU_TEST;
        d.dst   = OP_ACC;
        d.src   = OP_IMM;
        d.imm   = opcode[0] ? IMM_16 : IMM_8;
      end
      8'b1010101?: d.cls = C_STOS;
      8'b1010110?: d.cls = C_LODS;
      8'b1010111?: begin
        d.cls   = C_SCAS;
        d.alu   = ALU_CMP;
      end

      8'b1011????: begin
        d.cls   = C_MOV;
        d.w     = opcode[3];
        d.dst   = OP_OPREG;
        d.src   = OP_IMM;
        d.imm   = opcode[3] ? IMM_16 : IMM_8;
      end

      8'b1100?000: begin
        d.cls   = opcode[3] ? C_RETF : C_RET;
        d.imm   = IMM_16;
        d.w     = 1'b1;
      end
      8'b1100?010: begin
        d.cls   = opcode[3] ? C_RETF : C_RET;
        d.imm   = IMM_16;
        d.w     = 1'b1;
      end

      8'b1100?0?1: begin
        d.cls   = opcode[3] ? C_RETF : C_RET;
        d.w     = 1'b1;
      end

      8'b1100010?: begin
        d.cls   = C_LXS;
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.w     = 1'b1;
      end
      8'b1100011?: begin
        d.cls   = C_MOV;
        d.modrm = 1'b1;
        d.dst   = OP_RM;
        d.src   = OP_IMM;
        d.imm   = opcode[0] ? IMM_16 : IMM_8;
      end

      8'b11001100: d.cls = C_INT3;
      8'b11001101: begin
        d.cls   = C_INT;
        d.imm   = IMM_8;
      end
      8'b11001110: d.cls = C_INTO;
      8'b11001111: begin
        d.cls   = C_IRET;
        d.w     = 1'b1;
      end

      8'b110100??: begin
        d.cls   = C_SHIFT;
        d.alu   = alu_op_t'({2'b01, reg3});
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = OP_RM;
      end
      8'b11010100: begin
        d.cls   = C_AAM;
        d.alu   = ALU_OR;
        d.imm   = IMM_8;
        d.w     = 1'b0;
      end
      8'b11010101: begin
        d.cls   = C_AAD;
        d.alu   = ALU_ADD;
        d.imm   = IMM_8;
        d.w     = 1'b0;
      end
      8'b11010110: d.cls = C_SALC;
      8'b11010111: d.cls = C_XLAT;
      8'b11011???: begin
        d.cls   = C_NOP;
        d.modrm = 1'b1;
      end

      8'b111000??: begin
        d.cls   = (opcode[1:0] == 2'b11) ? C_JCXZ : C_LOOP;
        d.imm   = IMM_8S;
        d.w     = 1'b1;
      end
      8'b1110010?: begin
        d.cls   = C_IN;
        d.imm   = IMM_8;
      end
      8'b1110011?: begin
        d.cls   = C_OUT;
        d.imm   = IMM_8;
      end
      8'b11101000: begin
        d.cls   = C_CALL_REL;
        d.imm   = IMM_16;
        d.w     = 1'b1;
      end
      8'b11101001: begin
        d.cls   = C_JMP_REL;
        d.imm   = IMM_16;
        d.w     = 1'b1;
      end
      8'b11101010: begin
        d.cls   = C_JMP_FAR;
        d.imm   = IMM_32;
        d.w     = 1'b1;
      end
      8'b11101011: begin
        d.cls   = C_JMP_REL;
        d.imm   = IMM_8S;
        d.w     = 1'b1;
      end
      8'b1110110?: d.cls = C_IN;
      8'b1110111?: d.cls = C_OUT;

      8'b111100??: d.prefix = 1'b1;
      8'b11110100: d.cls = C_HLT;
      8'b11110101: d.cls = C_FLAGOP;
      8'b1111011?: begin
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = OP_RM;
        case (reg3)
          3'd0, 3'd1: begin
            d.cls = C_ALU;
            d.alu = ALU_TEST;
            d.src = OP_IMM;
            d.imm = opcode[0] ? IMM_16 : IMM_8;
          end
          3'd2: begin d.cls = C_ALU; d.alu = ALU_NOT; end
          3'd3: begin d.cls = C_ALU; d.alu = ALU_NEG; end
          default: d.cls = C_MULDIV;
        endcase
      end
      8'b11111000,
      8'b11111001,
      8'b11111010,
      8'b11111011,
      8'b11111100,
      8'b11111101: d.cls = C_FLAGOP;

      8'b11111110: begin
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.dst   = OP_RM;
        d.w     = 1'b0;

        case (reg3)
          3'd0:    begin d.cls = C_ALU; d.alu = ALU_INC; end
          3'd1:    begin d.cls = C_ALU; d.alu = ALU_DEC; end
          default: d.cls = C_NOP;
        endcase
      end
      8'b11111111: begin
        d.modrm = 1'b1;
        d.rd_rm = 1'b1;
        d.w     = 1'b1;

        case (reg3)
          3'd0:    begin d.cls = C_ALU; d.alu = ALU_INC; d.dst = OP_RM; end
          3'd1:    begin d.cls = C_ALU; d.alu = ALU_DEC; d.dst = OP_RM; end
          3'd2:    d.cls = C_CALL_RM;
          3'd3:    d.cls = C_CALL_FARM;
          3'd4:    d.cls = C_JMP_RM;
          3'd5:    d.cls = C_JMP_FARM;
          default: begin d.cls = C_PUSH; d.src = OP_RM; end
        endcase
      end

      default: begin
        d.cls = C_NOP;
      end
    endcase

    if (CPU186) begin
      case (opcode)
        8'h60, 8'h61, 8'h62, 8'h68, 8'h69, 8'h6A, 8'h6B, 8'h6C, 8'h6D, 8'h6E, 8'h6F,
        8'hC0, 8'hC1, 8'hC8, 8'hC9: begin
          d.prefix = 1'b0;
          d.modrm  = 1'b0;
          d.moffs  = 1'b0;
          d.rd_rm  = 1'b0;
          d.w      = 1'b1;
          d.imm    = IMM_NONE;
          d.alu    = ALU_ADD;
          d.dst    = OP_NONE;
          d.src    = OP_NONE;
          case (opcode)
            8'h60:   d.cls = C_PUSHA;
            8'h61:   d.cls = C_POPA;
            8'h62: begin
              d.cls   = C_BOUND;
              d.modrm = 1'b1;
              d.rd_rm = 1'b1;
            end
            8'h68, 8'h6A: begin
              d.cls = C_PUSH;
              d.src = OP_IMM;
              d.imm = opcode[1] ? IMM_8S : IMM_16;
            end
            8'h69, 8'h6B: begin
              d.cls   = C_IMUL3;
              d.modrm = 1'b1;
              d.rd_rm = 1'b1;
              d.imm   = opcode[1] ? IMM_8S : IMM_16;
            end
            8'h6C, 8'h6D: begin
              d.cls = C_INS;
              d.w   = opcode[0];
            end
            8'h6E, 8'h6F: begin
              d.cls = C_OUTS;
              d.w   = opcode[0];
            end
            8'hC0, 8'hC1: begin
              d.cls   = C_SHIFT;
              d.alu   = (reg3 == 3'd6) ? ALU_SHL : alu_op_t'({2'b01, reg3});
              d.modrm = 1'b1;
              d.rd_rm = 1'b1;
              d.dst   = OP_RM;
              d.w     = opcode[0];
              d.imm   = IMM_8;
            end
            8'hC8: begin
              d.cls = C_ENTER;
              d.imm = IMM_24;
            end
            default: d.cls = C_LEAVE;
          endcase
        end
        8'hD0, 8'hD1, 8'hD2, 8'hD3: begin
          if (reg3 == 3'd6) d.alu = ALU_SHL;
        end
        default: ;
      endcase
    end
  end

endmodule

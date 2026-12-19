package opl2_rom_pkg;

  function automatic logic [11:0] logsin(input logic [7:0] i);
    case (i)
      8'd0: logsin = 12'd2137; 8'd1: logsin = 12'd1731; 8'd2: logsin = 12'd1543; 8'd3: logsin = 12'd1419;
      8'd4: logsin = 12'd1326; 8'd5: logsin = 12'd1252; 8'd6: logsin = 12'd1190; 8'd7: logsin = 12'd1137;
      8'd8: logsin = 12'd1091; 8'd9: logsin = 12'd1050; 8'd10: logsin = 12'd1013; 8'd11: logsin = 12'd979;
      8'd12: logsin = 12'd949; 8'd13: logsin = 12'd920; 8'd14: logsin = 12'd894; 8'd15: logsin = 12'd869;
      8'd16: logsin = 12'd846; 8'd17: logsin = 12'd825; 8'd18: logsin = 12'd804; 8'd19: logsin = 12'd785;
      8'd20: logsin = 12'd767; 8'd21: logsin = 12'd749; 8'd22: logsin = 12'd732; 8'd23: logsin = 12'd717;
      8'd24: logsin = 12'd701; 8'd25: logsin = 12'd687; 8'd26: logsin = 12'd672; 8'd27: logsin = 12'd659;
      8'd28: logsin = 12'd646; 8'd29: logsin = 12'd633; 8'd30: logsin = 12'd621; 8'd31: logsin = 12'd609;
      8'd32: logsin = 12'd598; 8'd33: logsin = 12'd587; 8'd34: logsin = 12'd576; 8'd35: logsin = 12'd566;
      8'd36: logsin = 12'd556; 8'd37: logsin = 12'd546; 8'd38: logsin = 12'd536; 8'd39: logsin = 12'd527;
      8'd40: logsin = 12'd518; 8'd41: logsin = 12'd509; 8'd42: logsin = 12'd501; 8'd43: logsin = 12'd492;
      8'd44: logsin = 12'd484; 8'd45: logsin = 12'd476; 8'd46: logsin = 12'd468; 8'd47: logsin = 12'd461;
      8'd48: logsin = 12'd453; 8'd49: logsin = 12'd446; 8'd50: logsin = 12'd439; 8'd51: logsin = 12'd432;
      8'd52: logsin = 12'd425; 8'd53: logsin = 12'd418; 8'd54: logsin = 12'd411; 8'd55: logsin = 12'd405;
      8'd56: logsin = 12'd399; 8'd57: logsin = 12'd392; 8'd58: logsin = 12'd386; 8'd59: logsin = 12'd380;
      8'd60: logsin = 12'd375; 8'd61: logsin = 12'd369; 8'd62: logsin = 12'd363; 8'd63: logsin = 12'd358;
      8'd64: logsin = 12'd352; 8'd65: logsin = 12'd347; 8'd66: logsin = 12'd341; 8'd67: logsin = 12'd336;
      8'd68: logsin = 12'd331; 8'd69: logsin = 12'd326; 8'd70: logsin = 12'd321; 8'd71: logsin = 12'd316;
      8'd72: logsin = 12'd311; 8'd73: logsin = 12'd307; 8'd74: logsin = 12'd302; 8'd75: logsin = 12'd297;
      8'd76: logsin = 12'd293; 8'd77: logsin = 12'd289; 8'd78: logsin = 12'd284; 8'd79: logsin = 12'd280;
      8'd80: logsin = 12'd276; 8'd81: logsin = 12'd271; 8'd82: logsin = 12'd267; 8'd83: logsin = 12'd263;
      8'd84: logsin = 12'd259; 8'd85: logsin = 12'd255; 8'd86: logsin = 12'd251; 8'd87: logsin = 12'd248;
      8'd88: logsin = 12'd244; 8'd89: logsin = 12'd240; 8'd90: logsin = 12'd236; 8'd91: logsin = 12'd233;
      8'd92: logsin = 12'd229; 8'd93: logsin = 12'd226; 8'd94: logsin = 12'd222; 8'd95: logsin = 12'd219;
      8'd96: logsin = 12'd215; 8'd97: logsin = 12'd212; 8'd98: logsin = 12'd209; 8'd99: logsin = 12'd205;
      8'd100: logsin = 12'd202; 8'd101: logsin = 12'd199; 8'd102: logsin = 12'd196; 8'd103: logsin = 12'd193;
      8'd104: logsin = 12'd190; 8'd105: logsin = 12'd187; 8'd106: logsin = 12'd184; 8'd107: logsin = 12'd181;
      8'd108: logsin = 12'd178; 8'd109: logsin = 12'd175; 8'd110: logsin = 12'd172; 8'd111: logsin = 12'd169;
      8'd112: logsin = 12'd167; 8'd113: logsin = 12'd164; 8'd114: logsin = 12'd161; 8'd115: logsin = 12'd159;
      8'd116: logsin = 12'd156; 8'd117: logsin = 12'd153; 8'd118: logsin = 12'd151; 8'd119: logsin = 12'd148;
      8'd120: logsin = 12'd146; 8'd121: logsin = 12'd143; 8'd122: logsin = 12'd141; 8'd123: logsin = 12'd138;
      8'd124: logsin = 12'd136; 8'd125: logsin = 12'd134; 8'd126: logsin = 12'd131; 8'd127: logsin = 12'd129;
      8'd128: logsin = 12'd127; 8'd129: logsin = 12'd125; 8'd130: logsin = 12'd122; 8'd131: logsin = 12'd120;
      8'd132: logsin = 12'd118; 8'd133: logsin = 12'd116; 8'd134: logsin = 12'd114; 8'd135: logsin = 12'd112;
      8'd136: logsin = 12'd110; 8'd137: logsin = 12'd108; 8'd138: logsin = 12'd106; 8'd139: logsin = 12'd104;
      8'd140: logsin = 12'd102; 8'd141: logsin = 12'd100; 8'd142: logsin = 12'd98; 8'd143: logsin = 12'd96;
      8'd144: logsin = 12'd94; 8'd145: logsin = 12'd92; 8'd146: logsin = 12'd91; 8'd147: logsin = 12'd89;
      8'd148: logsin = 12'd87; 8'd149: logsin = 12'd85; 8'd150: logsin = 12'd83; 8'd151: logsin = 12'd82;
      8'd152: logsin = 12'd80; 8'd153: logsin = 12'd78; 8'd154: logsin = 12'd77; 8'd155: logsin = 12'd75;
      8'd156: logsin = 12'd74; 8'd157: logsin = 12'd72; 8'd158: logsin = 12'd70; 8'd159: logsin = 12'd69;
      8'd160: logsin = 12'd67; 8'd161: logsin = 12'd66; 8'd162: logsin = 12'd64; 8'd163: logsin = 12'd63;
      8'd164: logsin = 12'd62; 8'd165: logsin = 12'd60; 8'd166: logsin = 12'd59; 8'd167: logsin = 12'd57;
      8'd168: logsin = 12'd56; 8'd169: logsin = 12'd55; 8'd170: logsin = 12'd53; 8'd171: logsin = 12'd52;
      8'd172: logsin = 12'd51; 8'd173: logsin = 12'd49; 8'd174: logsin = 12'd48; 8'd175: logsin = 12'd47;
      8'd176: logsin = 12'd46; 8'd177: logsin = 12'd45; 8'd178: logsin = 12'd43; 8'd179: logsin = 12'd42;
      8'd180: logsin = 12'd41; 8'd181: logsin = 12'd40; 8'd182: logsin = 12'd39; 8'd183: logsin = 12'd38;
      8'd184: logsin = 12'd37; 8'd185: logsin = 12'd36; 8'd186: logsin = 12'd35; 8'd187: logsin = 12'd34;
      8'd188: logsin = 12'd33; 8'd189: logsin = 12'd32; 8'd190: logsin = 12'd31; 8'd191: logsin = 12'd30;
      8'd192: logsin = 12'd29; 8'd193: logsin = 12'd28; 8'd194: logsin = 12'd27; 8'd195: logsin = 12'd26;
      8'd196: logsin = 12'd25; 8'd197: logsin = 12'd24; 8'd198: logsin = 12'd23; 8'd199: logsin = 12'd23;
      8'd200: logsin = 12'd22; 8'd201: logsin = 12'd21; 8'd202: logsin = 12'd20; 8'd203: logsin = 12'd20;
      8'd204: logsin = 12'd19; 8'd205: logsin = 12'd18; 8'd206: logsin = 12'd17; 8'd207: logsin = 12'd17;
      8'd208: logsin = 12'd16; 8'd209: logsin = 12'd15; 8'd210: logsin = 12'd15; 8'd211: logsin = 12'd14;
      8'd212: logsin = 12'd13; 8'd213: logsin = 12'd13; 8'd214: logsin = 12'd12; 8'd215: logsin = 12'd12;
      8'd216: logsin = 12'd11; 8'd217: logsin = 12'd10; 8'd218: logsin = 12'd10; 8'd219: logsin = 12'd9;
      8'd220: logsin = 12'd9; 8'd221: logsin = 12'd8; 8'd222: logsin = 12'd8; 8'd223: logsin = 12'd7;
      8'd224: logsin = 12'd7; 8'd225: logsin = 12'd7; 8'd226: logsin = 12'd6; 8'd227: logsin = 12'd6;
      8'd228: logsin = 12'd5; 8'd229: logsin = 12'd5; 8'd230: logsin = 12'd5; 8'd231: logsin = 12'd4;
      8'd232: logsin = 12'd4; 8'd233: logsin = 12'd4; 8'd234: logsin = 12'd3; 8'd235: logsin = 12'd3;
      8'd236: logsin = 12'd3; 8'd237: logsin = 12'd2; 8'd238: logsin = 12'd2; 8'd239: logsin = 12'd2;
      8'd240: logsin = 12'd2; 8'd241: logsin = 12'd1; 8'd242: logsin = 12'd1; 8'd243: logsin = 12'd1;
      8'd244: logsin = 12'd1; 8'd245: logsin = 12'd1; 8'd246: logsin = 12'd1; 8'd247: logsin = 12'd1;
      8'd248: logsin = 12'd0; 8'd249: logsin = 12'd0; 8'd250: logsin = 12'd0; 8'd251: logsin = 12'd0;
      8'd252: logsin = 12'd0; 8'd253: logsin = 12'd0; 8'd254: logsin = 12'd0; 8'd255: logsin = 12'd0;
      default: logsin = '0;
    endcase
  endfunction

  function automatic logic [9:0] expo(input logic [7:0] i);
    case (i)
      8'd0: expo = 10'd0; 8'd1: expo = 10'd3; 8'd2: expo = 10'd6; 8'd3: expo = 10'd8;
      8'd4: expo = 10'd11; 8'd5: expo = 10'd14; 8'd6: expo = 10'd17; 8'd7: expo = 10'd20;
      8'd8: expo = 10'd22; 8'd9: expo = 10'd25; 8'd10: expo = 10'd28; 8'd11: expo = 10'd31;
      8'd12: expo = 10'd34; 8'd13: expo = 10'd37; 8'd14: expo = 10'd40; 8'd15: expo = 10'd42;
      8'd16: expo = 10'd45; 8'd17: expo = 10'd48; 8'd18: expo = 10'd51; 8'd19: expo = 10'd54;
      8'd20: expo = 10'd57; 8'd21: expo = 10'd60; 8'd22: expo = 10'd63; 8'd23: expo = 10'd66;
      8'd24: expo = 10'd69; 8'd25: expo = 10'd72; 8'd26: expo = 10'd75; 8'd27: expo = 10'd78;
      8'd28: expo = 10'd81; 8'd29: expo = 10'd84; 8'd30: expo = 10'd87; 8'd31: expo = 10'd90;
      8'd32: expo = 10'd93; 8'd33: expo = 10'd96; 8'd34: expo = 10'd99; 8'd35: expo = 10'd102;
      8'd36: expo = 10'd105; 8'd37: expo = 10'd108; 8'd38: expo = 10'd111; 8'd39: expo = 10'd114;
      8'd40: expo = 10'd117; 8'd41: expo = 10'd120; 8'd42: expo = 10'd123; 8'd43: expo = 10'd126;
      8'd44: expo = 10'd130; 8'd45: expo = 10'd133; 8'd46: expo = 10'd136; 8'd47: expo = 10'd139;
      8'd48: expo = 10'd142; 8'd49: expo = 10'd145; 8'd50: expo = 10'd148; 8'd51: expo = 10'd152;
      8'd52: expo = 10'd155; 8'd53: expo = 10'd158; 8'd54: expo = 10'd161; 8'd55: expo = 10'd164;
      8'd56: expo = 10'd168; 8'd57: expo = 10'd171; 8'd58: expo = 10'd174; 8'd59: expo = 10'd177;
      8'd60: expo = 10'd181; 8'd61: expo = 10'd184; 8'd62: expo = 10'd187; 8'd63: expo = 10'd190;
      8'd64: expo = 10'd194; 8'd65: expo = 10'd197; 8'd66: expo = 10'd200; 8'd67: expo = 10'd204;
      8'd68: expo = 10'd207; 8'd69: expo = 10'd210; 8'd70: expo = 10'd214; 8'd71: expo = 10'd217;
      8'd72: expo = 10'd220; 8'd73: expo = 10'd224; 8'd74: expo = 10'd227; 8'd75: expo = 10'd231;
      8'd76: expo = 10'd234; 8'd77: expo = 10'd237; 8'd78: expo = 10'd241; 8'd79: expo = 10'd244;
      8'd80: expo = 10'd248; 8'd81: expo = 10'd251; 8'd82: expo = 10'd255; 8'd83: expo = 10'd258;
      8'd84: expo = 10'd262; 8'd85: expo = 10'd265; 8'd86: expo = 10'd268; 8'd87: expo = 10'd272;
      8'd88: expo = 10'd276; 8'd89: expo = 10'd279; 8'd90: expo = 10'd283; 8'd91: expo = 10'd286;
      8'd92: expo = 10'd290; 8'd93: expo = 10'd293; 8'd94: expo = 10'd297; 8'd95: expo = 10'd300;
      8'd96: expo = 10'd304; 8'd97: expo = 10'd308; 8'd98: expo = 10'd311; 8'd99: expo = 10'd315;
      8'd100: expo = 10'd318; 8'd101: expo = 10'd322; 8'd102: expo = 10'd326; 8'd103: expo = 10'd329;
      8'd104: expo = 10'd333; 8'd105: expo = 10'd337; 8'd106: expo = 10'd340; 8'd107: expo = 10'd344;
      8'd108: expo = 10'd348; 8'd109: expo = 10'd352; 8'd110: expo = 10'd355; 8'd111: expo = 10'd359;
      8'd112: expo = 10'd363; 8'd113: expo = 10'd367; 8'd114: expo = 10'd370; 8'd115: expo = 10'd374;
      8'd116: expo = 10'd378; 8'd117: expo = 10'd382; 8'd118: expo = 10'd385; 8'd119: expo = 10'd389;
      8'd120: expo = 10'd393; 8'd121: expo = 10'd397; 8'd122: expo = 10'd401; 8'd123: expo = 10'd405;
      8'd124: expo = 10'd409; 8'd125: expo = 10'd412; 8'd126: expo = 10'd416; 8'd127: expo = 10'd420;
      8'd128: expo = 10'd424; 8'd129: expo = 10'd428; 8'd130: expo = 10'd432; 8'd131: expo = 10'd436;
      8'd132: expo = 10'd440; 8'd133: expo = 10'd444; 8'd134: expo = 10'd448; 8'd135: expo = 10'd452;
      8'd136: expo = 10'd456; 8'd137: expo = 10'd460; 8'd138: expo = 10'd464; 8'd139: expo = 10'd468;
      8'd140: expo = 10'd472; 8'd141: expo = 10'd476; 8'd142: expo = 10'd480; 8'd143: expo = 10'd484;
      8'd144: expo = 10'd488; 8'd145: expo = 10'd492; 8'd146: expo = 10'd496; 8'd147: expo = 10'd501;
      8'd148: expo = 10'd505; 8'd149: expo = 10'd509; 8'd150: expo = 10'd513; 8'd151: expo = 10'd517;
      8'd152: expo = 10'd521; 8'd153: expo = 10'd526; 8'd154: expo = 10'd530; 8'd155: expo = 10'd534;
      8'd156: expo = 10'd538; 8'd157: expo = 10'd542; 8'd158: expo = 10'd547; 8'd159: expo = 10'd551;
      8'd160: expo = 10'd555; 8'd161: expo = 10'd560; 8'd162: expo = 10'd564; 8'd163: expo = 10'd568;
      8'd164: expo = 10'd572; 8'd165: expo = 10'd577; 8'd166: expo = 10'd581; 8'd167: expo = 10'd585;
      8'd168: expo = 10'd590; 8'd169: expo = 10'd594; 8'd170: expo = 10'd599; 8'd171: expo = 10'd603;
      8'd172: expo = 10'd607; 8'd173: expo = 10'd612; 8'd174: expo = 10'd616; 8'd175: expo = 10'd621;
      8'd176: expo = 10'd625; 8'd177: expo = 10'd630; 8'd178: expo = 10'd634; 8'd179: expo = 10'd639;
      8'd180: expo = 10'd643; 8'd181: expo = 10'd648; 8'd182: expo = 10'd652; 8'd183: expo = 10'd657;
      8'd184: expo = 10'd661; 8'd185: expo = 10'd666; 8'd186: expo = 10'd670; 8'd187: expo = 10'd675;
      8'd188: expo = 10'd680; 8'd189: expo = 10'd684; 8'd190: expo = 10'd689; 8'd191: expo = 10'd693;
      8'd192: expo = 10'd698; 8'd193: expo = 10'd703; 8'd194: expo = 10'd708; 8'd195: expo = 10'd712;
      8'd196: expo = 10'd717; 8'd197: expo = 10'd722; 8'd198: expo = 10'd726; 8'd199: expo = 10'd731;
      8'd200: expo = 10'd736; 8'd201: expo = 10'd741; 8'd202: expo = 10'd745; 8'd203: expo = 10'd750;
      8'd204: expo = 10'd755; 8'd205: expo = 10'd760; 8'd206: expo = 10'd765; 8'd207: expo = 10'd770;
      8'd208: expo = 10'd774; 8'd209: expo = 10'd779; 8'd210: expo = 10'd784; 8'd211: expo = 10'd789;
      8'd212: expo = 10'd794; 8'd213: expo = 10'd799; 8'd214: expo = 10'd804; 8'd215: expo = 10'd809;
      8'd216: expo = 10'd814; 8'd217: expo = 10'd819; 8'd218: expo = 10'd824; 8'd219: expo = 10'd829;
      8'd220: expo = 10'd834; 8'd221: expo = 10'd839; 8'd222: expo = 10'd844; 8'd223: expo = 10'd849;
      8'd224: expo = 10'd854; 8'd225: expo = 10'd859; 8'd226: expo = 10'd864; 8'd227: expo = 10'd869;
      8'd228: expo = 10'd874; 8'd229: expo = 10'd880; 8'd230: expo = 10'd885; 8'd231: expo = 10'd890;
      8'd232: expo = 10'd895; 8'd233: expo = 10'd900; 8'd234: expo = 10'd906; 8'd235: expo = 10'd911;
      8'd236: expo = 10'd916; 8'd237: expo = 10'd921; 8'd238: expo = 10'd927; 8'd239: expo = 10'd932;
      8'd240: expo = 10'd937; 8'd241: expo = 10'd942; 8'd242: expo = 10'd948; 8'd243: expo = 10'd953;
      8'd244: expo = 10'd959; 8'd245: expo = 10'd964; 8'd246: expo = 10'd969; 8'd247: expo = 10'd975;
      8'd248: expo = 10'd980; 8'd249: expo = 10'd986; 8'd250: expo = 10'd991; 8'd251: expo = 10'd996;
      8'd252: expo = 10'd1002; 8'd253: expo = 10'd1007; 8'd254: expo = 10'd1013; 8'd255: expo = 10'd1018;
      default: expo = '0;
    endcase
  endfunction

  function automatic logic [5:0] kslt(input logic [3:0] i);
    case (i)
      4'd0: kslt = 6'd0; 4'd1: kslt = 6'd24; 4'd2: kslt = 6'd32; 4'd3: kslt = 6'd37;
      4'd4: kslt = 6'd40; 4'd5: kslt = 6'd43; 4'd6: kslt = 6'd45; 4'd7: kslt = 6'd46;
      4'd8: kslt = 6'd48; 4'd9: kslt = 6'd49; 4'd10: kslt = 6'd51; 4'd11: kslt = 6'd52;
      4'd12: kslt = 6'd53; 4'd13: kslt = 6'd54; 4'd14: kslt = 6'd54; 4'd15: kslt = 6'd55;
      default: kslt = '0;
    endcase
  endfunction

  function automatic logic [4:0] mt(input logic [3:0] i);
    case (i)
      4'd0: mt = 5'd1; 4'd1: mt = 5'd2; 4'd2: mt = 5'd4; 4'd3: mt = 5'd6;
      4'd4: mt = 5'd8; 4'd5: mt = 5'd10; 4'd6: mt = 5'd12; 4'd7: mt = 5'd14;
      4'd8: mt = 5'd16; 4'd9: mt = 5'd18; 4'd10: mt = 5'd20; 4'd11: mt = 5'd20;
      4'd12: mt = 5'd24; 4'd13: mt = 5'd24; 4'd14: mt = 5'd30; 4'd15: mt = 5'd30;
      default: mt = '0;
    endcase
  endfunction

endpackage

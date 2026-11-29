// Port of blend2d/core/fonttagdataids_p.h, fonttagdataids.cpp and
// fonttagdatainfo.cpp (bl::FontTagData): tag <-> id tables and the
// generated perfect-hash lookups, converted mechanically from upstream
// (enum values, tag tables and hash tables are identical).

// ignore_for_file: constant_identifier_names

import 'dart:typed_data';

/// `kInvalidId`.
const int kInvalidId = 0xFFFFFFFF;

/// `TableId`.
abstract final class TableId {
  static const int kBASE = 0;
  static const int kCBDT = 1;
  static const int kCBLC = 2;
  static const int kCFF = 3;
  static const int kCFF2 = 4;
  static const int kCOLR = 5;
  static const int kCPAL = 6;
  static const int kDSIG = 7;
  static const int kEBDT = 8;
  static const int kEBLC = 9;
  static const int kEBSC = 10;
  static const int kGDEF = 11;
  static const int kGPOS = 12;
  static const int kGSUB = 13;
  static const int kHVAR = 14;
  static const int kJSTF = 15;
  static const int kLTSH = 16;
  static const int kMATH = 17;
  static const int kMERG = 18;
  static const int kMVAR = 19;
  static const int kOS_2 = 20;
  static const int kPCLT = 21;
  static const int kSTAT = 22;
  static const int kSVG = 23;
  static const int kVDMX = 24;
  static const int kVORG = 25;
  static const int kVVAR = 26;
  static const int kZAPF = 27;
  static const int kACNT = 28;
  static const int kANKR = 29;
  static const int kAVAR = 30;
  static const int kBDAT = 31;
  static const int kBHED = 32;
  static const int kBLOC = 33;
  static const int kBSLN = 34;
  static const int kCMAP = 35;
  static const int kCVAR = 36;
  static const int kCVT = 37;
  static const int kFDSC = 38;
  static const int kFEAT = 39;
  static const int kFMTX = 40;
  static const int kFOND = 41;
  static const int kFPGM = 42;
  static const int kFVAR = 43;
  static const int kGASP = 44;
  static const int kGCID = 45;
  static const int kGLYF = 46;
  static const int kGVAR = 47;
  static const int kHDMX = 48;
  static const int kHEAD = 49;
  static const int kHHEA = 50;
  static const int kHMTX = 51;
  static const int kJUST = 52;
  static const int kKERN = 53;
  static const int kKERX = 54;
  static const int kLCAR = 55;
  static const int kLOCA = 56;
  static const int kLTAG = 57;
  static const int kMAXP = 58;
  static const int kMETA = 59;
  static const int kMORT = 60;
  static const int kMORX = 61;
  static const int kNAME = 62;
  static const int kOPBD = 63;
  static const int kPOST = 64;
  static const int kPREP = 65;
  static const int kPROP = 66;
  static const int kSBIX = 67;
  static const int kTRAK = 68;
  static const int kVHEA = 69;
  static const int kVMTX = 70;
  static const int kXREF = 71;
  static const int kMaxValue = 71;
}

/// `kTableIdCount`.
const int kTableIdCount = 72;

/// `table_id_to_tag_table[]`.
final Uint32List tableIdToTagTable = Uint32List.fromList(const <int>[
  0x42415345,
  0x43424454,
  0x43424C43,
  0x43464620,
  0x43464632,
  0x434F4C52,
  0x4350414C,
  0x44534947,
  0x45424454,
  0x45424C43,
  0x45425343,
  0x47444546,
  0x47504F53,
  0x47535542,
  0x48564152,
  0x4A535446,
  0x4C545348,
  0x4D415448,
  0x4D455247,
  0x4D564152,
  0x4F532F32,
  0x50434C54,
  0x53544154,
  0x53564720,
  0x56444D58,
  0x564F5247,
  0x56564152,
  0x5A617066,
  0x61636E74,
  0x616E6B72,
  0x61766172,
  0x62646174,
  0x62686564,
  0x626C6F63,
  0x62736C6E,
  0x636D6170,
  0x63766172,
  0x63767420,
  0x66647363,
  0x66656174,
  0x666D7478,
  0x666F6E64,
  0x6670676D,
  0x66766172,
  0x67617370,
  0x67636964,
  0x676C7966,
  0x67766172,
  0x68646D78,
  0x68656164,
  0x68686561,
  0x686D7478,
  0x6A757374,
  0x6B65726E,
  0x6B657278,
  0x6C636172,
  0x6C6F6361,
  0x6C746167,
  0x6D617870,
  0x6D657461,
  0x6D6F7274,
  0x6D6F7278,
  0x6E616D65,
  0x6F706264,
  0x706F7374,
  0x70726570,
  0x70726F70,
  0x73626978,
  0x7472616B,
  0x76686561,
  0x766D7478,
  0x78726566,
]);

/// `ScriptId`.
abstract final class ScriptId {
  static const int kDFLT = 0;
  static const int kADLM = 1;
  static const int kAGHB = 2;
  static const int kAHOM = 3;
  static const int kARAB = 4;
  static const int kARMI = 5;
  static const int kARMN = 6;
  static const int kAVST = 7;
  static const int kBALI = 8;
  static const int kBAMU = 9;
  static const int kBASS = 10;
  static const int kBATK = 11;
  static const int kBENG = 12;
  static const int kBHKS = 13;
  static const int kBNG2 = 14;
  static const int kBOPO = 15;
  static const int kBRAH = 16;
  static const int kBRAI = 17;
  static const int kBUGI = 18;
  static const int kBUHD = 19;
  static const int kBYZM = 20;
  static const int kCAKM = 21;
  static const int kCANS = 22;
  static const int kCARI = 23;
  static const int kCHAM = 24;
  static const int kCHER = 25;
  static const int kCHRS = 26;
  static const int kCOPT = 27;
  static const int kCPMN = 28;
  static const int kCPRT = 29;
  static const int kCYRL = 30;
  static const int kDEV2 = 31;
  static const int kDEVA = 32;
  static const int kDIAK = 33;
  static const int kDOGR = 34;
  static const int kDSRT = 35;
  static const int kDUPL = 36;
  static const int kEGYP = 37;
  static const int kELBA = 38;
  static const int kELYM = 39;
  static const int kETHI = 40;
  static const int kGEOR = 41;
  static const int kGJR2 = 42;
  static const int kGLAG = 43;
  static const int kGONG = 44;
  static const int kGONM = 45;
  static const int kGOTH = 46;
  static const int kGRAN = 47;
  static const int kGREK = 48;
  static const int kGUJR = 49;
  static const int kGUR2 = 50;
  static const int kGURU = 51;
  static const int kHANG = 52;
  static const int kHANI = 53;
  static const int kHANO = 54;
  static const int kHATR = 55;
  static const int kHEBR = 56;
  static const int kHLUW = 57;
  static const int kHMNG = 58;
  static const int kHMNP = 59;
  static const int kHUNG = 60;
  static const int kITAL = 61;
  static const int kJAMO = 62;
  static const int kJAVA = 63;
  static const int kKALI = 64;
  static const int kKANA = 65;
  static const int kKHAR = 66;
  static const int kKHMR = 67;
  static const int kKHOJ = 68;
  static const int kKITS = 69;
  static const int kKND2 = 70;
  static const int kKNDA = 71;
  static const int kKTHI = 72;
  static const int kLANA = 73;
  static const int kLAO = 74;
  static const int kLATN = 75;
  static const int kLEPC = 76;
  static const int kLIMB = 77;
  static const int kLINA = 78;
  static const int kLINB = 79;
  static const int kLISU = 80;
  static const int kLYCI = 81;
  static const int kLYDI = 82;
  static const int kMAHJ = 83;
  static const int kMAKA = 84;
  static const int kMAND = 85;
  static const int kMANI = 86;
  static const int kMARC = 87;
  static const int kMATH = 88;
  static const int kMEDF = 89;
  static const int kMEND = 90;
  static const int kMERC = 91;
  static const int kMERO = 92;
  static const int kMLM2 = 93;
  static const int kMLYM = 94;
  static const int kMODI = 95;
  static const int kMONG = 96;
  static const int kMROO = 97;
  static const int kMTEI = 98;
  static const int kMULT = 99;
  static const int kMUSC = 100;
  static const int kMYM2 = 101;
  static const int kMYMR = 102;
  static const int kNAND = 103;
  static const int kNARB = 104;
  static const int kNBAT = 105;
  static const int kNEWA = 106;
  static const int kNKO = 107;
  static const int kNSHU = 108;
  static const int kOGAM = 109;
  static const int kOLCK = 110;
  static const int kORKH = 111;
  static const int kORY2 = 112;
  static const int kORYA = 113;
  static const int kOSGE = 114;
  static const int kOSMA = 115;
  static const int kOUGR = 116;
  static const int kPALM = 117;
  static const int kPAUC = 118;
  static const int kPERM = 119;
  static const int kPHAG = 120;
  static const int kPHLI = 121;
  static const int kPHLP = 122;
  static const int kPHNX = 123;
  static const int kPLRD = 124;
  static const int kPRTI = 125;
  static const int kRJNG = 126;
  static const int kROHG = 127;
  static const int kRUNR = 128;
  static const int kSAMR = 129;
  static const int kSARB = 130;
  static const int kSAUR = 131;
  static const int kSGNW = 132;
  static const int kSHAW = 133;
  static const int kSHRD = 134;
  static const int kSIDD = 135;
  static const int kSIND = 136;
  static const int kSINH = 137;
  static const int kSOGD = 138;
  static const int kSOGO = 139;
  static const int kSORA = 140;
  static const int kSOYO = 141;
  static const int kSUND = 142;
  static const int kSYLO = 143;
  static const int kSYRC = 144;
  static const int kTAGB = 145;
  static const int kTAKR = 146;
  static const int kTALE = 147;
  static const int kTALU = 148;
  static const int kTAML = 149;
  static const int kTANG = 150;
  static const int kTAVT = 151;
  static const int kTEL2 = 152;
  static const int kTELU = 153;
  static const int kTFNG = 154;
  static const int kTGLG = 155;
  static const int kTHAA = 156;
  static const int kTHAI = 157;
  static const int kTIBT = 158;
  static const int kTIRH = 159;
  static const int kTML2 = 160;
  static const int kTNSA = 161;
  static const int kTOTO = 162;
  static const int kUGAR = 163;
  static const int kVAI = 164;
  static const int kVITH = 165;
  static const int kWARA = 166;
  static const int kWCHO = 167;
  static const int kXPEO = 168;
  static const int kXSUX = 169;
  static const int kYEZI = 170;
  static const int kYI = 171;
  static const int kZANB = 172;
  static const int kMaxValue = 172;
}

/// `kScriptIdCount`.
const int kScriptIdCount = 173;

/// `script_id_to_tag_table[]`.
final Uint32List scriptIdToTagTable = Uint32List.fromList(const <int>[
  0x44464C54,
  0x61646C6D,
  0x61676862,
  0x61686F6D,
  0x61726162,
  0x61726D69,
  0x61726D6E,
  0x61767374,
  0x62616C69,
  0x62616D75,
  0x62617373,
  0x6261746B,
  0x62656E67,
  0x62686B73,
  0x626E6732,
  0x626F706F,
  0x62726168,
  0x62726169,
  0x62756769,
  0x62756864,
  0x62797A6D,
  0x63616B6D,
  0x63616E73,
  0x63617269,
  0x6368616D,
  0x63686572,
  0x63687273,
  0x636F7074,
  0x63706D6E,
  0x63707274,
  0x6379726C,
  0x64657632,
  0x64657661,
  0x6469616B,
  0x646F6772,
  0x64737274,
  0x6475706C,
  0x65677970,
  0x656C6261,
  0x656C796D,
  0x65746869,
  0x67656F72,
  0x676A7232,
  0x676C6167,
  0x676F6E67,
  0x676F6E6D,
  0x676F7468,
  0x6772616E,
  0x6772656B,
  0x67756A72,
  0x67757232,
  0x67757275,
  0x68616E67,
  0x68616E69,
  0x68616E6F,
  0x68617472,
  0x68656272,
  0x686C7577,
  0x686D6E67,
  0x686D6E70,
  0x68756E67,
  0x6974616C,
  0x6A616D6F,
  0x6A617661,
  0x6B616C69,
  0x6B616E61,
  0x6B686172,
  0x6B686D72,
  0x6B686F6A,
  0x6B697473,
  0x6B6E6432,
  0x6B6E6461,
  0x6B746869,
  0x6C616E61,
  0x6C616F20,
  0x6C61746E,
  0x6C657063,
  0x6C696D62,
  0x6C696E61,
  0x6C696E62,
  0x6C697375,
  0x6C796369,
  0x6C796469,
  0x6D61686A,
  0x6D616B61,
  0x6D616E64,
  0x6D616E69,
  0x6D617263,
  0x6D617468,
  0x6D656466,
  0x6D656E64,
  0x6D657263,
  0x6D65726F,
  0x6D6C6D32,
  0x6D6C796D,
  0x6D6F6469,
  0x6D6F6E67,
  0x6D726F6F,
  0x6D746569,
  0x6D756C74,
  0x6D757363,
  0x6D796D32,
  0x6D796D72,
  0x6E616E64,
  0x6E617262,
  0x6E626174,
  0x6E657761,
  0x6E6B6F20,
  0x6E736875,
  0x6F67616D,
  0x6F6C636B,
  0x6F726B68,
  0x6F727932,
  0x6F727961,
  0x6F736765,
  0x6F736D61,
  0x6F756772,
  0x70616C6D,
  0x70617563,
  0x7065726D,
  0x70686167,
  0x70686C69,
  0x70686C70,
  0x70686E78,
  0x706C7264,
  0x70727469,
  0x726A6E67,
  0x726F6867,
  0x72756E72,
  0x73616D72,
  0x73617262,
  0x73617572,
  0x73676E77,
  0x73686177,
  0x73687264,
  0x73696464,
  0x73696E64,
  0x73696E68,
  0x736F6764,
  0x736F676F,
  0x736F7261,
  0x736F796F,
  0x73756E64,
  0x73796C6F,
  0x73797263,
  0x74616762,
  0x74616B72,
  0x74616C65,
  0x74616C75,
  0x74616D6C,
  0x74616E67,
  0x74617674,
  0x74656C32,
  0x74656C75,
  0x74666E67,
  0x74676C67,
  0x74686161,
  0x74686169,
  0x74696274,
  0x74697268,
  0x746D6C32,
  0x746E7361,
  0x746F746F,
  0x75676172,
  0x76616920,
  0x76697468,
  0x77617261,
  0x7763686F,
  0x7870656F,
  0x78737578,
  0x79657A69,
  0x79692020,
  0x7A616E62,
]);

/// `LanguageId`.
abstract final class LanguageId {
  static const int kABA = 0;
  static const int kABK = 1;
  static const int kACH = 2;
  static const int kACR = 3;
  static const int kADY = 4;
  static const int kAFK = 5;
  static const int kAFR = 6;
  static const int kAGW = 7;
  static const int kAIO = 8;
  static const int kAKA = 9;
  static const int kAKB = 10;
  static const int kALS = 11;
  static const int kALT = 12;
  static const int kAMH = 13;
  static const int kANG = 14;
  static const int kAPPH = 15;
  static const int kARA = 16;
  static const int kARG = 17;
  static const int kARI = 18;
  static const int kARK = 19;
  static const int kASM = 20;
  static const int kAST = 21;
  static const int kATH = 22;
  static const int kAVN = 23;
  static const int kAVR = 24;
  static const int kAWA = 25;
  static const int kAYM = 26;
  static const int kAZB = 27;
  static const int kAZE = 28;
  static const int kBAD = 29;
  static const int kBAD0 = 30;
  static const int kBAG = 31;
  static const int kBAL = 32;
  static const int kBAN = 33;
  static const int kBAR = 34;
  static const int kBAU = 35;
  static const int kBBC = 36;
  static const int kBBR = 37;
  static const int kBCH = 38;
  static const int kBCR = 39;
  static const int kBDY = 40;
  static const int kBEL = 41;
  static const int kBEM = 42;
  static const int kBEN = 43;
  static const int kBGC = 44;
  static const int kBGQ = 45;
  static const int kBGR = 46;
  static const int kBHI = 47;
  static const int kBHO = 48;
  static const int kBIK = 49;
  static const int kBIL = 50;
  static const int kBIS = 51;
  static const int kBJJ = 52;
  static const int kBKF = 53;
  static const int kBLI = 54;
  static const int kBLK = 55;
  static const int kBLN = 56;
  static const int kBLT = 57;
  static const int kBMB = 58;
  static const int kBML = 59;
  static const int kBOS = 60;
  static const int kBPY = 61;
  static const int kBRE = 62;
  static const int kBRH = 63;
  static const int kBRI = 64;
  static const int kBRM = 65;
  static const int kBRX = 66;
  static const int kBSH = 67;
  static const int kBSK = 68;
  static const int kBTD = 69;
  static const int kBTI = 70;
  static const int kBTK = 71;
  static const int kBTM = 72;
  static const int kBTS = 73;
  static const int kBTX = 74;
  static const int kBTZ = 75;
  static const int kBUG = 76;
  static const int kBYV = 77;
  static const int kCAK = 78;
  static const int kCAT = 79;
  static const int kCBK = 80;
  static const int kCCHN = 81;
  static const int kCEB = 82;
  static const int kCGG = 83;
  static const int kCHA = 84;
  static const int kCHE = 85;
  static const int kCHG = 86;
  static const int kCHH = 87;
  static const int kCHI = 88;
  static const int kCHK = 89;
  static const int kCHK0 = 90;
  static const int kCHO = 91;
  static const int kCHP = 92;
  static const int kCHR = 93;
  static const int kCHU = 94;
  static const int kCHY = 95;
  static const int kCJA = 96;
  static const int kCJM = 97;
  static const int kCMR = 98;
  static const int kCOP = 99;
  static const int kCOR = 100;
  static const int kCOS = 101;
  static const int kCPP = 102;
  static const int kCRE = 103;
  static const int kCRR = 104;
  static const int kCRT = 105;
  static const int kCSB = 106;
  static const int kCSL = 107;
  static const int kCSY = 108;
  static const int kCTG = 109;
  static const int kCTT = 110;
  static const int kCUK = 111;
  static const int kDAG = 112;
  static const int kDAN = 113;
  static const int kDAR = 114;
  static const int kDAX = 115;
  static const int kDCR = 116;
  static const int kDEU = 117;
  static const int kDGO = 118;
  static const int kDGR = 119;
  static const int kDHG = 120;
  static const int kDHV = 121;
  static const int kDIQ = 122;
  static const int kDIV = 123;
  static const int kDJR = 124;
  static const int kDJR0 = 125;
  static const int kDNG = 126;
  static const int kDNJ = 127;
  static const int kDNK = 128;
  static const int kDRI = 129;
  static const int kDUJ = 130;
  static const int kDUN = 131;
  static const int kDZN = 132;
  static const int kEBI = 133;
  static const int kECR = 134;
  static const int kEDO = 135;
  static const int kEFI = 136;
  static const int kELL = 137;
  static const int kEMK = 138;
  static const int kENG = 139;
  static const int kERZ = 140;
  static const int kESP = 141;
  static const int kESU = 142;
  static const int kETI = 143;
  static const int kEUQ = 144;
  static const int kEVK = 145;
  static const int kEVN = 146;
  static const int kEWE = 147;
  static const int kFAN = 148;
  static const int kFAN0 = 149;
  static const int kFAR = 150;
  static const int kFAT = 151;
  static const int kFIN = 152;
  static const int kFJI = 153;
  static const int kFLE = 154;
  static const int kFMP = 155;
  static const int kFNE = 156;
  static const int kFON = 157;
  static const int kFOS = 158;
  static const int kFRA = 159;
  static const int kFRC = 160;
  static const int kFRI = 161;
  static const int kFRL = 162;
  static const int kFRP = 163;
  static const int kFTA = 164;
  static const int kFUL = 165;
  static const int kFUV = 166;
  static const int kGAD = 167;
  static const int kGAE = 168;
  static const int kGAG = 169;
  static const int kGAL = 170;
  static const int kGAR = 171;
  static const int kGAW = 172;
  static const int kGEZ = 173;
  static const int kGIH = 174;
  static const int kGIL = 175;
  static const int kGIL0 = 176;
  static const int kGKP = 177;
  static const int kGLK = 178;
  static const int kGMZ = 179;
  static const int kGNN = 180;
  static const int kGOG = 181;
  static const int kGON = 182;
  static const int kGRN = 183;
  static const int kGRO = 184;
  static const int kGUA = 185;
  static const int kGUC = 186;
  static const int kGUF = 187;
  static const int kGUJ = 188;
  static const int kGUZ = 189;
  static const int kHAI = 190;
  static const int kHAI0 = 191;
  static const int kHAL = 192;
  static const int kHAR = 193;
  static const int kHAU = 194;
  static const int kHAW = 195;
  static const int kHAY = 196;
  static const int kHAZ = 197;
  static const int kHBN = 198;
  static const int kHEI = 199;
  static const int kHER = 200;
  static const int kHIL = 201;
  static const int kHIN = 202;
  static const int kHMA = 203;
  static const int kHMD = 204;
  static const int kHMN = 205;
  static const int kHMO = 206;
  static const int kHMZ = 207;
  static const int kHND = 208;
  static const int kHO = 209;
  static const int kHRI = 210;
  static const int kHRV = 211;
  static const int kHUN = 212;
  static const int kHYE = 213;
  static const int kHYE0 = 214;
  static const int kIBA = 215;
  static const int kIBB = 216;
  static const int kIBO = 217;
  static const int kIDO = 218;
  static const int kIJO = 219;
  static const int kILE = 220;
  static const int kILO = 221;
  static const int kINA = 222;
  static const int kIND = 223;
  static const int kING = 224;
  static const int kINU = 225;
  static const int kINUK = 226;
  static const int kIPK = 227;
  static const int kIPPH = 228;
  static const int kIRI = 229;
  static const int kIRT = 230;
  static const int kIRU = 231;
  static const int kISL = 232;
  static const int kISM = 233;
  static const int kITA = 234;
  static const int kIWR = 235;
  static const int kJAM = 236;
  static const int kJAN = 237;
  static const int kJAV = 238;
  static const int kJBO = 239;
  static const int kJCT = 240;
  static const int kJII = 241;
  static const int kJUD = 242;
  static const int kJUL = 243;
  static const int kKAB = 244;
  static const int kKAB0 = 245;
  static const int kKAC = 246;
  static const int kKAL = 247;
  static const int kKAN = 248;
  static const int kKAR = 249;
  static const int kKAT = 250;
  static const int kKAW = 251;
  static const int kKAZ = 252;
  static const int kKDE = 253;
  static const int kKEA = 254;
  static const int kKEB = 255;
  static const int kKEK = 256;
  static const int kKGE = 257;
  static const int kKHA = 258;
  static const int kKHK = 259;
  static const int kKHM = 260;
  static const int kKHS = 261;
  static const int kKHT = 262;
  static const int kKHV = 263;
  static const int kKHW = 264;
  static const int kKIK = 265;
  static const int kKIR = 266;
  static const int kKIS = 267;
  static const int kKIU = 268;
  static const int kKJD = 269;
  static const int kKJP = 270;
  static const int kKJZ = 271;
  static const int kKKN = 272;
  static const int kKLM = 273;
  static const int kKMB = 274;
  static const int kKMN = 275;
  static const int kKMO = 276;
  static const int kKMS = 277;
  static const int kKMZ = 278;
  static const int kKNR = 279;
  static const int kKOD = 280;
  static const int kKOH = 281;
  static const int kKOK = 282;
  static const int kKOM = 283;
  static const int kKON = 284;
  static const int kKON0 = 285;
  static const int kKOP = 286;
  static const int kKOR = 287;
  static const int kKOS = 288;
  static const int kKOZ = 289;
  static const int kKPL = 290;
  static const int kKRI = 291;
  static const int kKRK = 292;
  static const int kKRL = 293;
  static const int kKRM = 294;
  static const int kKRN = 295;
  static const int kKRT = 296;
  static const int kKSH = 297;
  static const int kKSH0 = 298;
  static const int kKSI = 299;
  static const int kKSM = 300;
  static const int kKSW = 301;
  static const int kKUA = 302;
  static const int kKUI = 303;
  static const int kKUL = 304;
  static const int kKUM = 305;
  static const int kKUR = 306;
  static const int kKUU = 307;
  static const int kKUY = 308;
  static const int kKWK = 309;
  static const int kKYK = 310;
  static const int kKYU = 311;
  static const int kLAD = 312;
  static const int kLAH = 313;
  static const int kLAK = 314;
  static const int kLAM = 315;
  static const int kLAO = 316;
  static const int kLAT = 317;
  static const int kLAZ = 318;
  static const int kLCR = 319;
  static const int kLDK = 320;
  static const int kLEF = 321;
  static const int kLEZ = 322;
  static const int kLIJ = 323;
  static const int kLIM = 324;
  static const int kLIN = 325;
  static const int kLIS = 326;
  static const int kLJP = 327;
  static const int kLKI = 328;
  static const int kLMA = 329;
  static const int kLMB = 330;
  static const int kLMO = 331;
  static const int kLMW = 332;
  static const int kLOM = 333;
  static const int kLPO = 334;
  static const int kLRC = 335;
  static const int kLSB = 336;
  static const int kLSM = 337;
  static const int kLTH = 338;
  static const int kLTZ = 339;
  static const int kLUA = 340;
  static const int kLUB = 341;
  static const int kLUG = 342;
  static const int kLUH = 343;
  static const int kLUO = 344;
  static const int kLVI = 345;
  static const int kMAD = 346;
  static const int kMAG = 347;
  static const int kMAH = 348;
  static const int kMAJ = 349;
  static const int kMAK = 350;
  static const int kMAL = 351;
  static const int kMAM = 352;
  static const int kMAN = 353;
  static const int kMAP = 354;
  static const int kMAR = 355;
  static const int kMAW = 356;
  static const int kMBN = 357;
  static const int kMBO = 358;
  static const int kMCH = 359;
  static const int kMCR = 360;
  static const int kMDE = 361;
  static const int kMDR = 362;
  static const int kMEN = 363;
  static const int kMER = 364;
  static const int kMFA = 365;
  static const int kMFE = 366;
  static const int kMIN = 367;
  static const int kMIZ = 368;
  static const int kMKD = 369;
  static const int kMKR = 370;
  static const int kMKW = 371;
  static const int kMLE = 372;
  static const int kMLG = 373;
  static const int kMLN = 374;
  static const int kMLR = 375;
  static const int kMLY = 376;
  static const int kMND = 377;
  static const int kMNG = 378;
  static const int kMNI = 379;
  static const int kMNK = 380;
  static const int kMNX = 381;
  static const int kMOH = 382;
  static const int kMOK = 383;
  static const int kMOL = 384;
  static const int kMON = 385;
  static const int kMONT = 386;
  static const int kMOR = 387;
  static const int kMOS = 388;
  static const int kMRI = 389;
  static const int kMTH = 390;
  static const int kMTS = 391;
  static const int kMUN = 392;
  static const int kMUS = 393;
  static const int kMWL = 394;
  static const int kMWW = 395;
  static const int kMYN = 396;
  static const int kMZN = 397;
  static const int kNAG = 398;
  static const int kNAH = 399;
  static const int kNAN = 400;
  static const int kNAP = 401;
  static const int kNAS = 402;
  static const int kNAU = 403;
  static const int kNAV = 404;
  static const int kNCR = 405;
  static const int kNDB = 406;
  static const int kNDC = 407;
  static const int kNDG = 408;
  static const int kNDS = 409;
  static const int kNEP = 410;
  static const int kNEW = 411;
  static const int kNGA = 412;
  static const int kNGR = 413;
  static const int kNHC = 414;
  static const int kNIS = 415;
  static const int kNIU = 416;
  static const int kNKL = 417;
  static const int kNKO = 418;
  static const int kNLD = 419;
  static const int kNOE = 420;
  static const int kNOG = 421;
  static const int kNOR = 422;
  static const int kNOV = 423;
  static const int kNSM = 424;
  static const int kNSO = 425;
  static const int kNTA = 426;
  static const int kNTO = 427;
  static const int kNYM = 428;
  static const int kNYN = 429;
  static const int kNZA = 430;
  static const int kOCI = 431;
  static const int kOCR = 432;
  static const int kOJB = 433;
  static const int kORI = 434;
  static const int kORO = 435;
  static const int kOSS = 436;
  static const int kPAA = 437;
  static const int kPAG = 438;
  static const int kPAL = 439;
  static const int kPAM = 440;
  static const int kPAN = 441;
  static const int kPAP = 442;
  static const int kPAP0 = 443;
  static const int kPAS = 444;
  static const int kPAU = 445;
  static const int kPCC = 446;
  static const int kPCD = 447;
  static const int kPDC = 448;
  static const int kPGR = 449;
  static const int kPHK = 450;
  static const int kPIH = 451;
  static const int kPIL = 452;
  static const int kPLG = 453;
  static const int kPLK = 454;
  static const int kPMS = 455;
  static const int kPNB = 456;
  static const int kPOH = 457;
  static const int kPON = 458;
  static const int kPRO = 459;
  static const int kPTG = 460;
  static const int kPWO = 461;
  static const int kQIN = 462;
  static const int kQUC = 463;
  static const int kQUH = 464;
  static const int kQUZ = 465;
  static const int kQVI = 466;
  static const int kQWH = 467;
  static const int kRAJ = 468;
  static const int kRAR = 469;
  static const int kRBU = 470;
  static const int kRCR = 471;
  static const int kREJ = 472;
  static const int kRHG = 473;
  static const int kRIA = 474;
  static const int kRIF = 475;
  static const int kRIT = 476;
  static const int kRKW = 477;
  static const int kRMS = 478;
  static const int kRMY = 479;
  static const int kROM = 480;
  static const int kROY = 481;
  static const int kRSY = 482;
  static const int kRTM = 483;
  static const int kRUA = 484;
  static const int kRUN = 485;
  static const int kRUP = 486;
  static const int kRUS = 487;
  static const int kSAD = 488;
  static const int kSAN = 489;
  static const int kSAS = 490;
  static const int kSAT = 491;
  static const int kSAY = 492;
  static const int kSCN = 493;
  static const int kSCO = 494;
  static const int kSCS = 495;
  static const int kSEK = 496;
  static const int kSEL = 497;
  static const int kSFM = 498;
  static const int kSGA = 499;
  static const int kSGO = 500;
  static const int kSGS = 501;
  static const int kSHI = 502;
  static const int kSHN = 503;
  static const int kSIB = 504;
  static const int kSID = 505;
  static const int kSIG = 506;
  static const int kSKS = 507;
  static const int kSKY = 508;
  static const int kSLA = 509;
  static const int kSLV = 510;
  static const int kSML = 511;
  static const int kSMO = 512;
  static const int kSNA = 513;
  static const int kSNA0 = 514;
  static const int kSND = 515;
  static const int kSNH = 516;
  static const int kSNK = 517;
  static const int kSOG = 518;
  static const int kSOP = 519;
  static const int kSOT = 520;
  static const int kSQI = 521;
  static const int kSRB = 522;
  static const int kSRD = 523;
  static const int kSRK = 524;
  static const int kSRR = 525;
  static const int kSSL = 526;
  static const int kSSM = 527;
  static const int kSTQ = 528;
  static const int kSUK = 529;
  static const int kSUN = 530;
  static const int kSUR = 531;
  static const int kSVA = 532;
  static const int kSVE = 533;
  static const int kSWA = 534;
  static const int kSWK = 535;
  static const int kSWZ = 536;
  static const int kSXT = 537;
  static const int kSXU = 538;
  static const int kSYL = 539;
  static const int kSYR = 540;
  static const int kSYRE = 541;
  static const int kSYRJ = 542;
  static const int kSYRN = 543;
  static const int kSZL = 544;
  static const int kTAB = 545;
  static const int kTAJ = 546;
  static const int kTAM = 547;
  static const int kTAT = 548;
  static const int kTCR = 549;
  static const int kTDD = 550;
  static const int kTEL = 551;
  static const int kTET = 552;
  static const int kTGL = 553;
  static const int kTGN = 554;
  static const int kTGR = 555;
  static const int kTGY = 556;
  static const int kTHA = 557;
  static const int kTHT = 558;
  static const int kTIB = 559;
  static const int kTIV = 560;
  static const int kTJL = 561;
  static const int kTKM = 562;
  static const int kTLI = 563;
  static const int kTMH = 564;
  static const int kTMN = 565;
  static const int kTNA = 566;
  static const int kTNE = 567;
  static const int kTNG = 568;
  static const int kTOD = 569;
  static const int kTOD0 = 570;
  static const int kTPI = 571;
  static const int kTRK = 572;
  static const int kTSG = 573;
  static const int kTSJ = 574;
  static const int kTUA = 575;
  static const int kTUL = 576;
  static const int kTUM = 577;
  static const int kTUV = 578;
  static const int kTVL = 579;
  static const int kTWI = 580;
  static const int kTYZ = 581;
  static const int kTZM = 582;
  static const int kTZO = 583;
  static const int kUDM = 584;
  static const int kUKR = 585;
  static const int kUMB = 586;
  static const int kURD = 587;
  static const int kUSB = 588;
  static const int kUYG = 589;
  static const int kUZB = 590;
  static const int kVEC = 591;
  static const int kVEN = 592;
  static const int kVIT = 593;
  static const int kVOL = 594;
  static const int kVRO = 595;
  static const int kWA = 596;
  static const int kWAG = 597;
  static const int kWAR = 598;
  static const int kWCI = 599;
  static const int kWCR = 600;
  static const int kWEL = 601;
  static const int kWLF = 602;
  static const int kWLN = 603;
  static const int kWTM = 604;
  static const int kXBD = 605;
  static const int kXHS = 606;
  static const int kXJB = 607;
  static const int kXKF = 608;
  static const int kXOG = 609;
  static const int kXPE = 610;
  static const int kXUB = 611;
  static const int kXUJ = 612;
  static const int kYAK = 613;
  static const int kYAO = 614;
  static const int kYAP = 615;
  static const int kYBA = 616;
  static const int kYCR = 617;
  static const int kYGP = 618;
  static const int kYIC = 619;
  static const int kYIM = 620;
  static const int kYNA = 621;
  static const int kYWQ = 622;
  static const int kZEA = 623;
  static const int kZGH = 624;
  static const int kZHA = 625;
  static const int kZHH = 626;
  static const int kZHP = 627;
  static const int kZHS = 628;
  static const int kZHT = 629;
  static const int kZHTM = 630;
  static const int kZND = 631;
  static const int kZUL = 632;
  static const int kZZA = 633;
  static const int kMaxValue = 633;
}

/// `kLanguageIdCount`.
const int kLanguageIdCount = 634;

/// `language_id_to_tag_table[]`.
final Uint32List languageIdToTagTable = Uint32List.fromList(const <int>[
  0x41424120,
  0x41424B20,
  0x41434820,
  0x41435220,
  0x41445920,
  0x41464B20,
  0x41465220,
  0x41475720,
  0x41494F20,
  0x414B4120,
  0x414B4220,
  0x414C5320,
  0x414C5420,
  0x414D4820,
  0x414E4720,
  0x41505048,
  0x41524120,
  0x41524720,
  0x41524920,
  0x41524B20,
  0x41534D20,
  0x41535420,
  0x41544820,
  0x41564E20,
  0x41565220,
  0x41574120,
  0x41594D20,
  0x415A4220,
  0x415A4520,
  0x42414420,
  0x42414430,
  0x42414720,
  0x42414C20,
  0x42414E20,
  0x42415220,
  0x42415520,
  0x42424320,
  0x42425220,
  0x42434820,
  0x42435220,
  0x42445920,
  0x42454C20,
  0x42454D20,
  0x42454E20,
  0x42474320,
  0x42475120,
  0x42475220,
  0x42484920,
  0x42484F20,
  0x42494B20,
  0x42494C20,
  0x42495320,
  0x424A4A20,
  0x424B4620,
  0x424C4920,
  0x424C4B20,
  0x424C4E20,
  0x424C5420,
  0x424D4220,
  0x424D4C20,
  0x424F5320,
  0x42505920,
  0x42524520,
  0x42524820,
  0x42524920,
  0x42524D20,
  0x42525820,
  0x42534820,
  0x42534B20,
  0x42544420,
  0x42544920,
  0x42544B20,
  0x42544D20,
  0x42545320,
  0x42545820,
  0x42545A20,
  0x42554720,
  0x42595620,
  0x43414B20,
  0x43415420,
  0x43424B20,
  0x4343484E,
  0x43454220,
  0x43474720,
  0x43484120,
  0x43484520,
  0x43484720,
  0x43484820,
  0x43484920,
  0x43484B20,
  0x43484B30,
  0x43484F20,
  0x43485020,
  0x43485220,
  0x43485520,
  0x43485920,
  0x434A4120,
  0x434A4D20,
  0x434D5220,
  0x434F5020,
  0x434F5220,
  0x434F5320,
  0x43505020,
  0x43524520,
  0x43525220,
  0x43525420,
  0x43534220,
  0x43534C20,
  0x43535920,
  0x43544720,
  0x43545420,
  0x43554B20,
  0x44414720,
  0x44414E20,
  0x44415220,
  0x44415820,
  0x44435220,
  0x44455520,
  0x44474F20,
  0x44475220,
  0x44484720,
  0x44485620,
  0x44495120,
  0x44495620,
  0x444A5220,
  0x444A5230,
  0x444E4720,
  0x444E4A20,
  0x444E4B20,
  0x44524920,
  0x44554A20,
  0x44554E20,
  0x445A4E20,
  0x45424920,
  0x45435220,
  0x45444F20,
  0x45464920,
  0x454C4C20,
  0x454D4B20,
  0x454E4720,
  0x45525A20,
  0x45535020,
  0x45535520,
  0x45544920,
  0x45555120,
  0x45564B20,
  0x45564E20,
  0x45574520,
  0x46414E20,
  0x46414E30,
  0x46415220,
  0x46415420,
  0x46494E20,
  0x464A4920,
  0x464C4520,
  0x464D5020,
  0x464E4520,
  0x464F4E20,
  0x464F5320,
  0x46524120,
  0x46524320,
  0x46524920,
  0x46524C20,
  0x46525020,
  0x46544120,
  0x46554C20,
  0x46555620,
  0x47414420,
  0x47414520,
  0x47414720,
  0x47414C20,
  0x47415220,
  0x47415720,
  0x47455A20,
  0x47494820,
  0x47494C20,
  0x47494C30,
  0x474B5020,
  0x474C4B20,
  0x474D5A20,
  0x474E4E20,
  0x474F4720,
  0x474F4E20,
  0x47524E20,
  0x47524F20,
  0x47554120,
  0x47554320,
  0x47554620,
  0x47554A20,
  0x47555A20,
  0x48414920,
  0x48414930,
  0x48414C20,
  0x48415220,
  0x48415520,
  0x48415720,
  0x48415920,
  0x48415A20,
  0x48424E20,
  0x48454920,
  0x48455220,
  0x48494C20,
  0x48494E20,
  0x484D4120,
  0x484D4420,
  0x484D4E20,
  0x484D4F20,
  0x484D5A20,
  0x484E4420,
  0x484F2020,
  0x48524920,
  0x48525620,
  0x48554E20,
  0x48594520,
  0x48594530,
  0x49424120,
  0x49424220,
  0x49424F20,
  0x49444F20,
  0x494A4F20,
  0x494C4520,
  0x494C4F20,
  0x494E4120,
  0x494E4420,
  0x494E4720,
  0x494E5520,
  0x494E554B,
  0x49504B20,
  0x49505048,
  0x49524920,
  0x49525420,
  0x49525520,
  0x49534C20,
  0x49534D20,
  0x49544120,
  0x49575220,
  0x4A414D20,
  0x4A414E20,
  0x4A415620,
  0x4A424F20,
  0x4A435420,
  0x4A494920,
  0x4A554420,
  0x4A554C20,
  0x4B414220,
  0x4B414230,
  0x4B414320,
  0x4B414C20,
  0x4B414E20,
  0x4B415220,
  0x4B415420,
  0x4B415720,
  0x4B415A20,
  0x4B444520,
  0x4B454120,
  0x4B454220,
  0x4B454B20,
  0x4B474520,
  0x4B484120,
  0x4B484B20,
  0x4B484D20,
  0x4B485320,
  0x4B485420,
  0x4B485620,
  0x4B485720,
  0x4B494B20,
  0x4B495220,
  0x4B495320,
  0x4B495520,
  0x4B4A4420,
  0x4B4A5020,
  0x4B4A5A20,
  0x4B4B4E20,
  0x4B4C4D20,
  0x4B4D4220,
  0x4B4D4E20,
  0x4B4D4F20,
  0x4B4D5320,
  0x4B4D5A20,
  0x4B4E5220,
  0x4B4F4420,
  0x4B4F4820,
  0x4B4F4B20,
  0x4B4F4D20,
  0x4B4F4E20,
  0x4B4F4E30,
  0x4B4F5020,
  0x4B4F5220,
  0x4B4F5320,
  0x4B4F5A20,
  0x4B504C20,
  0x4B524920,
  0x4B524B20,
  0x4B524C20,
  0x4B524D20,
  0x4B524E20,
  0x4B525420,
  0x4B534820,
  0x4B534830,
  0x4B534920,
  0x4B534D20,
  0x4B535720,
  0x4B554120,
  0x4B554920,
  0x4B554C20,
  0x4B554D20,
  0x4B555220,
  0x4B555520,
  0x4B555920,
  0x4B574B20,
  0x4B594B20,
  0x4B595520,
  0x4C414420,
  0x4C414820,
  0x4C414B20,
  0x4C414D20,
  0x4C414F20,
  0x4C415420,
  0x4C415A20,
  0x4C435220,
  0x4C444B20,
  0x4C454620,
  0x4C455A20,
  0x4C494A20,
  0x4C494D20,
  0x4C494E20,
  0x4C495320,
  0x4C4A5020,
  0x4C4B4920,
  0x4C4D4120,
  0x4C4D4220,
  0x4C4D4F20,
  0x4C4D5720,
  0x4C4F4D20,
  0x4C504F20,
  0x4C524320,
  0x4C534220,
  0x4C534D20,
  0x4C544820,
  0x4C545A20,
  0x4C554120,
  0x4C554220,
  0x4C554720,
  0x4C554820,
  0x4C554F20,
  0x4C564920,
  0x4D414420,
  0x4D414720,
  0x4D414820,
  0x4D414A20,
  0x4D414B20,
  0x4D414C20,
  0x4D414D20,
  0x4D414E20,
  0x4D415020,
  0x4D415220,
  0x4D415720,
  0x4D424E20,
  0x4D424F20,
  0x4D434820,
  0x4D435220,
  0x4D444520,
  0x4D445220,
  0x4D454E20,
  0x4D455220,
  0x4D464120,
  0x4D464520,
  0x4D494E20,
  0x4D495A20,
  0x4D4B4420,
  0x4D4B5220,
  0x4D4B5720,
  0x4D4C4520,
  0x4D4C4720,
  0x4D4C4E20,
  0x4D4C5220,
  0x4D4C5920,
  0x4D4E4420,
  0x4D4E4720,
  0x4D4E4920,
  0x4D4E4B20,
  0x4D4E5820,
  0x4D4F4820,
  0x4D4F4B20,
  0x4D4F4C20,
  0x4D4F4E20,
  0x4D4F4E54,
  0x4D4F5220,
  0x4D4F5320,
  0x4D524920,
  0x4D544820,
  0x4D545320,
  0x4D554E20,
  0x4D555320,
  0x4D574C20,
  0x4D575720,
  0x4D594E20,
  0x4D5A4E20,
  0x4E414720,
  0x4E414820,
  0x4E414E20,
  0x4E415020,
  0x4E415320,
  0x4E415520,
  0x4E415620,
  0x4E435220,
  0x4E444220,
  0x4E444320,
  0x4E444720,
  0x4E445320,
  0x4E455020,
  0x4E455720,
  0x4E474120,
  0x4E475220,
  0x4E484320,
  0x4E495320,
  0x4E495520,
  0x4E4B4C20,
  0x4E4B4F20,
  0x4E4C4420,
  0x4E4F4520,
  0x4E4F4720,
  0x4E4F5220,
  0x4E4F5620,
  0x4E534D20,
  0x4E534F20,
  0x4E544120,
  0x4E544F20,
  0x4E594D20,
  0x4E594E20,
  0x4E5A4120,
  0x4F434920,
  0x4F435220,
  0x4F4A4220,
  0x4F524920,
  0x4F524F20,
  0x4F535320,
  0x50414120,
  0x50414720,
  0x50414C20,
  0x50414D20,
  0x50414E20,
  0x50415020,
  0x50415030,
  0x50415320,
  0x50415520,
  0x50434320,
  0x50434420,
  0x50444320,
  0x50475220,
  0x50484B20,
  0x50494820,
  0x50494C20,
  0x504C4720,
  0x504C4B20,
  0x504D5320,
  0x504E4220,
  0x504F4820,
  0x504F4E20,
  0x50524F20,
  0x50544720,
  0x50574F20,
  0x51494E20,
  0x51554320,
  0x51554820,
  0x51555A20,
  0x51564920,
  0x51574820,
  0x52414A20,
  0x52415220,
  0x52425520,
  0x52435220,
  0x52454A20,
  0x52484720,
  0x52494120,
  0x52494620,
  0x52495420,
  0x524B5720,
  0x524D5320,
  0x524D5920,
  0x524F4D20,
  0x524F5920,
  0x52535920,
  0x52544D20,
  0x52554120,
  0x52554E20,
  0x52555020,
  0x52555320,
  0x53414420,
  0x53414E20,
  0x53415320,
  0x53415420,
  0x53415920,
  0x53434E20,
  0x53434F20,
  0x53435320,
  0x53454B20,
  0x53454C20,
  0x53464D20,
  0x53474120,
  0x53474F20,
  0x53475320,
  0x53484920,
  0x53484E20,
  0x53494220,
  0x53494420,
  0x53494720,
  0x534B5320,
  0x534B5920,
  0x534C4120,
  0x534C5620,
  0x534D4C20,
  0x534D4F20,
  0x534E4120,
  0x534E4130,
  0x534E4420,
  0x534E4820,
  0x534E4B20,
  0x534F4720,
  0x534F5020,
  0x534F5420,
  0x53514920,
  0x53524220,
  0x53524420,
  0x53524B20,
  0x53525220,
  0x53534C20,
  0x53534D20,
  0x53545120,
  0x53554B20,
  0x53554E20,
  0x53555220,
  0x53564120,
  0x53564520,
  0x53574120,
  0x53574B20,
  0x53575A20,
  0x53585420,
  0x53585520,
  0x53594C20,
  0x53595220,
  0x53595245,
  0x5359524A,
  0x5359524E,
  0x535A4C20,
  0x54414220,
  0x54414A20,
  0x54414D20,
  0x54415420,
  0x54435220,
  0x54444420,
  0x54454C20,
  0x54455420,
  0x54474C20,
  0x54474E20,
  0x54475220,
  0x54475920,
  0x54484120,
  0x54485420,
  0x54494220,
  0x54495620,
  0x544A4C20,
  0x544B4D20,
  0x544C4920,
  0x544D4820,
  0x544D4E20,
  0x544E4120,
  0x544E4520,
  0x544E4720,
  0x544F4420,
  0x544F4430,
  0x54504920,
  0x54524B20,
  0x54534720,
  0x54534A20,
  0x54554120,
  0x54554C20,
  0x54554D20,
  0x54555620,
  0x54564C20,
  0x54574920,
  0x54595A20,
  0x545A4D20,
  0x545A4F20,
  0x55444D20,
  0x554B5220,
  0x554D4220,
  0x55524420,
  0x55534220,
  0x55594720,
  0x555A4220,
  0x56454320,
  0x56454E20,
  0x56495420,
  0x564F4C20,
  0x56524F20,
  0x57412020,
  0x57414720,
  0x57415220,
  0x57434920,
  0x57435220,
  0x57454C20,
  0x574C4620,
  0x574C4E20,
  0x57544D20,
  0x58424420,
  0x58485320,
  0x584A4220,
  0x584B4620,
  0x584F4720,
  0x58504520,
  0x58554220,
  0x58554A20,
  0x59414B20,
  0x59414F20,
  0x59415020,
  0x59424120,
  0x59435220,
  0x59475020,
  0x59494320,
  0x59494D20,
  0x594E4120,
  0x59575120,
  0x5A454120,
  0x5A474820,
  0x5A484120,
  0x5A484820,
  0x5A485020,
  0x5A485320,
  0x5A485420,
  0x5A48544D,
  0x5A4E4420,
  0x5A554C20,
  0x5A5A4120,
]);

/// `FeatureId`.
abstract final class FeatureId {
  static const int kAALT = 0;
  static const int kABVF = 1;
  static const int kABVM = 2;
  static const int kABVS = 3;
  static const int kAFRC = 4;
  static const int kAKHN = 5;
  static const int kBLWF = 6;
  static const int kBLWM = 7;
  static const int kBLWS = 8;
  static const int kC2PC = 9;
  static const int kC2SC = 10;
  static const int kCALT = 11;
  static const int kCASE = 12;
  static const int kCCMP = 13;
  static const int kCFAR = 14;
  static const int kCHWS = 15;
  static const int kCJCT = 16;
  static const int kCLIG = 17;
  static const int kCPCT = 18;
  static const int kCPSP = 19;
  static const int kCSWH = 20;
  static const int kCURS = 21;
  static const int kCV01 = 22;
  static const int kCV02 = 23;
  static const int kCV03 = 24;
  static const int kCV04 = 25;
  static const int kCV05 = 26;
  static const int kCV06 = 27;
  static const int kCV07 = 28;
  static const int kCV08 = 29;
  static const int kCV09 = 30;
  static const int kCV10 = 31;
  static const int kCV11 = 32;
  static const int kCV12 = 33;
  static const int kCV13 = 34;
  static const int kCV14 = 35;
  static const int kCV15 = 36;
  static const int kCV16 = 37;
  static const int kCV17 = 38;
  static const int kCV18 = 39;
  static const int kCV19 = 40;
  static const int kCV20 = 41;
  static const int kCV21 = 42;
  static const int kCV22 = 43;
  static const int kCV23 = 44;
  static const int kCV24 = 45;
  static const int kCV25 = 46;
  static const int kCV26 = 47;
  static const int kCV27 = 48;
  static const int kCV28 = 49;
  static const int kCV29 = 50;
  static const int kCV30 = 51;
  static const int kCV31 = 52;
  static const int kCV32 = 53;
  static const int kCV33 = 54;
  static const int kCV34 = 55;
  static const int kCV35 = 56;
  static const int kCV36 = 57;
  static const int kCV37 = 58;
  static const int kCV38 = 59;
  static const int kCV39 = 60;
  static const int kCV40 = 61;
  static const int kCV41 = 62;
  static const int kCV42 = 63;
  static const int kCV43 = 64;
  static const int kCV44 = 65;
  static const int kCV45 = 66;
  static const int kCV46 = 67;
  static const int kCV47 = 68;
  static const int kCV48 = 69;
  static const int kCV49 = 70;
  static const int kCV50 = 71;
  static const int kCV51 = 72;
  static const int kCV52 = 73;
  static const int kCV53 = 74;
  static const int kCV54 = 75;
  static const int kCV55 = 76;
  static const int kCV56 = 77;
  static const int kCV57 = 78;
  static const int kCV58 = 79;
  static const int kCV59 = 80;
  static const int kCV60 = 81;
  static const int kCV61 = 82;
  static const int kCV62 = 83;
  static const int kCV63 = 84;
  static const int kCV64 = 85;
  static const int kCV65 = 86;
  static const int kCV66 = 87;
  static const int kCV67 = 88;
  static const int kCV68 = 89;
  static const int kCV69 = 90;
  static const int kCV70 = 91;
  static const int kCV71 = 92;
  static const int kCV72 = 93;
  static const int kCV73 = 94;
  static const int kCV74 = 95;
  static const int kCV75 = 96;
  static const int kCV76 = 97;
  static const int kCV77 = 98;
  static const int kCV78 = 99;
  static const int kCV79 = 100;
  static const int kCV80 = 101;
  static const int kCV81 = 102;
  static const int kCV82 = 103;
  static const int kCV83 = 104;
  static const int kCV84 = 105;
  static const int kCV85 = 106;
  static const int kCV86 = 107;
  static const int kCV87 = 108;
  static const int kCV88 = 109;
  static const int kCV89 = 110;
  static const int kCV90 = 111;
  static const int kCV91 = 112;
  static const int kCV92 = 113;
  static const int kCV93 = 114;
  static const int kCV94 = 115;
  static const int kCV95 = 116;
  static const int kCV96 = 117;
  static const int kCV97 = 118;
  static const int kCV98 = 119;
  static const int kCV99 = 120;
  static const int kDIST = 121;
  static const int kDLIG = 122;
  static const int kDNOM = 123;
  static const int kDTLS = 124;
  static const int kEXPT = 125;
  static const int kFALT = 126;
  static const int kFIN2 = 127;
  static const int kFIN3 = 128;
  static const int kFINA = 129;
  static const int kFLAC = 130;
  static const int kFRAC = 131;
  static const int kFWID = 132;
  static const int kHALF = 133;
  static const int kHALN = 134;
  static const int kHALT = 135;
  static const int kHIST = 136;
  static const int kHKNA = 137;
  static const int kHLIG = 138;
  static const int kHNGL = 139;
  static const int kHOJO = 140;
  static const int kHWID = 141;
  static const int kINIT = 142;
  static const int kISOL = 143;
  static const int kITAL = 144;
  static const int kJALT = 145;
  static const int kJP04 = 146;
  static const int kJP78 = 147;
  static const int kJP83 = 148;
  static const int kJP90 = 149;
  static const int kKERN = 150;
  static const int kLFBD = 151;
  static const int kLIGA = 152;
  static const int kLJMO = 153;
  static const int kLNUM = 154;
  static const int kLOCL = 155;
  static const int kLTRA = 156;
  static const int kLTRM = 157;
  static const int kMARK = 158;
  static const int kMED2 = 159;
  static const int kMEDI = 160;
  static const int kMGRK = 161;
  static const int kMKMK = 162;
  static const int kMSET = 163;
  static const int kNALT = 164;
  static const int kNLCK = 165;
  static const int kNUKT = 166;
  static const int kNUMR = 167;
  static const int kONUM = 168;
  static const int kOPBD = 169;
  static const int kORDN = 170;
  static const int kORNM = 171;
  static const int kPALT = 172;
  static const int kPCAP = 173;
  static const int kPKNA = 174;
  static const int kPNUM = 175;
  static const int kPREF = 176;
  static const int kPRES = 177;
  static const int kPSTF = 178;
  static const int kPSTS = 179;
  static const int kPWID = 180;
  static const int kQWID = 181;
  static const int kRAND = 182;
  static const int kRCLT = 183;
  static const int kRKRF = 184;
  static const int kRLIG = 185;
  static const int kRPHF = 186;
  static const int kRTBD = 187;
  static const int kRTLA = 188;
  static const int kRTLM = 189;
  static const int kRUBY = 190;
  static const int kRVRN = 191;
  static const int kSALT = 192;
  static const int kSINF = 193;
  static const int kSIZE = 194;
  static const int kSMCP = 195;
  static const int kSMPL = 196;
  static const int kSS01 = 197;
  static const int kSS02 = 198;
  static const int kSS03 = 199;
  static const int kSS04 = 200;
  static const int kSS05 = 201;
  static const int kSS06 = 202;
  static const int kSS07 = 203;
  static const int kSS08 = 204;
  static const int kSS09 = 205;
  static const int kSS10 = 206;
  static const int kSS11 = 207;
  static const int kSS12 = 208;
  static const int kSS13 = 209;
  static const int kSS14 = 210;
  static const int kSS15 = 211;
  static const int kSS16 = 212;
  static const int kSS17 = 213;
  static const int kSS18 = 214;
  static const int kSS19 = 215;
  static const int kSS20 = 216;
  static const int kSSTY = 217;
  static const int kSTCH = 218;
  static const int kSUBS = 219;
  static const int kSUPS = 220;
  static const int kSWSH = 221;
  static const int kTITL = 222;
  static const int kTJMO = 223;
  static const int kTNAM = 224;
  static const int kTNUM = 225;
  static const int kTRAD = 226;
  static const int kTWID = 227;
  static const int kUNIC = 228;
  static const int kVALT = 229;
  static const int kVATU = 230;
  static const int kVCHW = 231;
  static const int kVERT = 232;
  static const int kVHAL = 233;
  static const int kVJMO = 234;
  static const int kVKNA = 235;
  static const int kVKRN = 236;
  static const int kVPAL = 237;
  static const int kVRT2 = 238;
  static const int kVRTR = 239;
  static const int kZERO = 240;
  static const int kMaxValue = 240;
}

/// `kFeatureIdCount`.
const int kFeatureIdCount = 241;

/// `feature_id_to_tag_table[]`.
final Uint32List featureIdToTagTable = Uint32List.fromList(const <int>[
  0x61616C74,
  0x61627666,
  0x6162766D,
  0x61627673,
  0x61667263,
  0x616B686E,
  0x626C7766,
  0x626C776D,
  0x626C7773,
  0x63327063,
  0x63327363,
  0x63616C74,
  0x63617365,
  0x63636D70,
  0x63666172,
  0x63687773,
  0x636A6374,
  0x636C6967,
  0x63706374,
  0x63707370,
  0x63737768,
  0x63757273,
  0x63763031,
  0x63763032,
  0x63763033,
  0x63763034,
  0x63763035,
  0x63763036,
  0x63763037,
  0x63763038,
  0x63763039,
  0x63763130,
  0x63763131,
  0x63763132,
  0x63763133,
  0x63763134,
  0x63763135,
  0x63763136,
  0x63763137,
  0x63763138,
  0x63763139,
  0x63763230,
  0x63763231,
  0x63763232,
  0x63763233,
  0x63763234,
  0x63763235,
  0x63763236,
  0x63763237,
  0x63763238,
  0x63763239,
  0x63763330,
  0x63763331,
  0x63763332,
  0x63763333,
  0x63763334,
  0x63763335,
  0x63763336,
  0x63763337,
  0x63763338,
  0x63763339,
  0x63763430,
  0x63763431,
  0x63763432,
  0x63763433,
  0x63763434,
  0x63763435,
  0x63763436,
  0x63763437,
  0x63763438,
  0x63763439,
  0x63763530,
  0x63763531,
  0x63763532,
  0x63763533,
  0x63763534,
  0x63763535,
  0x63763536,
  0x63763537,
  0x63763538,
  0x63763539,
  0x63763630,
  0x63763631,
  0x63763632,
  0x63763633,
  0x63763634,
  0x63763635,
  0x63763636,
  0x63763637,
  0x63763638,
  0x63763639,
  0x63763730,
  0x63763731,
  0x63763732,
  0x63763733,
  0x63763734,
  0x63763735,
  0x63763736,
  0x63763737,
  0x63763738,
  0x63763739,
  0x63763830,
  0x63763831,
  0x63763832,
  0x63763833,
  0x63763834,
  0x63763835,
  0x63763836,
  0x63763837,
  0x63763838,
  0x63763839,
  0x63763930,
  0x63763931,
  0x63763932,
  0x63763933,
  0x63763934,
  0x63763935,
  0x63763936,
  0x63763937,
  0x63763938,
  0x63763939,
  0x64697374,
  0x646C6967,
  0x646E6F6D,
  0x64746C73,
  0x65787074,
  0x66616C74,
  0x66696E32,
  0x66696E33,
  0x66696E61,
  0x666C6163,
  0x66726163,
  0x66776964,
  0x68616C66,
  0x68616C6E,
  0x68616C74,
  0x68697374,
  0x686B6E61,
  0x686C6967,
  0x686E676C,
  0x686F6A6F,
  0x68776964,
  0x696E6974,
  0x69736F6C,
  0x6974616C,
  0x6A616C74,
  0x6A703034,
  0x6A703738,
  0x6A703833,
  0x6A703930,
  0x6B65726E,
  0x6C666264,
  0x6C696761,
  0x6C6A6D6F,
  0x6C6E756D,
  0x6C6F636C,
  0x6C747261,
  0x6C74726D,
  0x6D61726B,
  0x6D656432,
  0x6D656469,
  0x6D67726B,
  0x6D6B6D6B,
  0x6D736574,
  0x6E616C74,
  0x6E6C636B,
  0x6E756B74,
  0x6E756D72,
  0x6F6E756D,
  0x6F706264,
  0x6F72646E,
  0x6F726E6D,
  0x70616C74,
  0x70636170,
  0x706B6E61,
  0x706E756D,
  0x70726566,
  0x70726573,
  0x70737466,
  0x70737473,
  0x70776964,
  0x71776964,
  0x72616E64,
  0x72636C74,
  0x726B7266,
  0x726C6967,
  0x72706866,
  0x72746264,
  0x72746C61,
  0x72746C6D,
  0x72756279,
  0x7276726E,
  0x73616C74,
  0x73696E66,
  0x73697A65,
  0x736D6370,
  0x736D706C,
  0x73733031,
  0x73733032,
  0x73733033,
  0x73733034,
  0x73733035,
  0x73733036,
  0x73733037,
  0x73733038,
  0x73733039,
  0x73733130,
  0x73733131,
  0x73733132,
  0x73733133,
  0x73733134,
  0x73733135,
  0x73733136,
  0x73733137,
  0x73733138,
  0x73733139,
  0x73733230,
  0x73737479,
  0x73746368,
  0x73756273,
  0x73757073,
  0x73777368,
  0x7469746C,
  0x746A6D6F,
  0x746E616D,
  0x746E756D,
  0x74726164,
  0x74776964,
  0x756E6963,
  0x76616C74,
  0x76617475,
  0x76636877,
  0x76657274,
  0x7668616C,
  0x766A6D6F,
  0x766B6E61,
  0x766B726E,
  0x7670616C,
  0x76727432,
  0x76727472,
  0x7A65726F,
]);

/// `BaselineId`.
abstract final class BaselineId {
  static const int kICFC = 0;
  static const int kIDCE = 1;
  static const int kHANG = 2;
  static const int kICFB = 3;
  static const int kICFT = 4;
  static const int kIDEO = 5;
  static const int kIDTP = 6;
  static const int kMATH = 7;
  static const int kROMN = 8;
  static const int kMaxValue = 8;
}

/// `kBaselineIdCount`.
const int kBaselineIdCount = 9;

/// `baseline_id_to_tag_table[]`.
final Uint32List baselineIdToTagTable = Uint32List.fromList(const <int>[
  0x49636663,
  0x49646365,
  0x68616E67,
  0x69636662,
  0x69636674,
  0x6964656F,
  0x69647470,
  0x6D617468,
  0x726F6D6E,
]);

/// `VariationId`.
abstract final class VariationId {
  static const int kITAL = 0;
  static const int kOPSZ = 1;
  static const int kSLNT = 2;
  static const int kWDTH = 3;
  static const int kWGHT = 4;
  static const int kMaxValue = 4;
}

/// `kVariationIdCount`.
const int kVariationIdCount = 5;

/// `variation_id_to_tag_table[]`.
final Uint32List variationIdToTagTable = Uint32List.fromList(const <int>[
  0x6974616C,
  0x6F70737A,
  0x736C6E74,
  0x77647468,
  0x77676874,
]);

final Uint8List _tableTagToId_hash_table = Uint8List.fromList(const <int>[
  44,
  0,
  0,
  26,
  0,
  0,
  0,
  0,
  0,
  0,
  71,
  67,
  0,
  0,
  24,
  6,
  46,
  0,
  43,
  30,
  29,
  39,
  1,
  49,
  0,
  0,
  0,
  69,
  31,
  19,
  14,
  63,
  0,
  0,
  52,
  0,
  0,
  0,
  40,
  0,
  17,
  0,
  34,
  0,
  47,
  33,
  28,
  0,
  37,
  62,
  20,
  0,
  11,
  0,
  50,
  0,
  18,
  0,
  0,
  0,
  0,
  38,
  70,
  2,
  5,
  13,
  0,
  0,
  0,
  23,
  36,
  0,
  22,
  8,
  0,
  0,
  7,
  45,
  0,
  64,
  48,
  0,
  25,
  55,
  0,
  0,
  41,
  16,
  10,
  51,
  59,
  0,
  0,
  57,
  0,
  66,
  61,
  0,
  58,
  0,
  4,
  0,
  0,
  0,
  21,
  53,
  0,
  15,
  0,
  35,
  32,
  0,
  0,
  68,
  9,
  0,
  60,
  0,
  42,
  0,
  54,
  0,
  27,
  0,
  0,
  3,
  56,
  12,
]);

/// `table_tag_to_id()`.
int tableTagToId(int tag) {
  final int h1 = ((tag * 907879475) & 0xFFFFFFFF) >> 25;
  final int i1 = _tableTagToId_hash_table[h1];
  int index = 0xFFFFFFFF;

  if (tableIdToTagTable[i1] == tag) index = i1;

  if (tag == 1886545264) index = 65;

  return index;
}

final Uint8List _scriptTagToId_hash_table = Uint8List.fromList(const <int>[
  45,
  0,
  162,
  127,
  94,
  21,
  140,
  113,
  122,
  0,
  0,
  50,
  65,
  4,
  126,
  32,
  124,
  107,
  78,
  59,
  0,
  133,
  128,
  20,
  101,
  120,
  0,
  51,
  54,
  55,
  83,
  0,
  156,
  154,
  97,
  144,
  0,
  109,
  52,
  6,
  74,
  151,
  145,
  23,
  90,
  73,
  0,
  42,
  121,
  79,
  149,
  115,
  158,
  164,
  0,
  112,
  30,
  85,
  46,
  129,
  0,
  63,
  0,
  136,
  40,
  160,
  0,
  93,
  138,
  91,
  71,
  44,
  26,
  68,
  170,
  0,
  29,
  0,
  49,
  146,
  0,
  33,
  87,
  0,
  130,
  11,
  98,
  0,
  141,
  36,
  110,
  0,
  152,
  105,
  89,
  18,
  72,
  69,
  0,
  53,
  116,
  0,
  150,
  96,
  31,
  1,
  15,
  0,
  153,
  171,
  0,
  142,
  0,
  75,
  111,
  84,
  157,
  0,
  16,
  0,
  0,
  148,
  134,
  48,
  0,
  10,
  0,
  125,
  80,
  0,
  0,
  0,
  39,
  0,
  0,
  0,
  88,
  41,
  0,
  0,
  147,
  5,
  28,
  132,
  57,
  38,
  167,
  19,
  0,
  17,
  0,
  0,
  169,
  95,
  123,
  0,
  0,
  0,
  70,
  47,
  99,
  0,
  159,
  67,
  0,
  0,
  7,
  8,
  0,
  0,
  131,
  0,
  0,
  168,
  62,
  0,
  161,
  165,
  0,
  25,
  27,
  0,
  155,
  92,
  0,
  0,
  137,
  61,
  0,
  106,
  0,
  0,
  0,
  143,
  117,
  56,
  119,
  3,
  0,
  0,
  82,
  0,
  0,
  102,
  118,
  0,
  0,
  77,
  0,
  0,
  0,
  86,
  2,
  0,
  0,
  64,
  14,
  135,
  114,
  43,
  139,
  0,
  100,
  163,
  0,
  24,
  0,
  60,
  104,
  108,
  0,
  9,
  34,
  103,
  0,
  0,
  172,
  0,
  0,
  0,
  0,
  37,
  35,
  22,
  0,
  166,
  13,
  0,
  12,
  76,
  81,
  66,
  0,
  0,
  58,
  0,
]);

/// `script_tag_to_id()`.
int scriptTagToId(int tag) {
  final int h1 = ((tag * 516816048) & 0xFFFFFFFF) >> 24;
  final int h2 = ((tag * 670046653) & 0xFFFFFFFF) >> 24;

  final int i1 = _scriptTagToId_hash_table[h1];
  final int i2 = _scriptTagToId_hash_table[h2];

  int index = 0xFFFFFFFF;

  if (scriptIdToTagTable[i1] == tag) index = i1;

  if (scriptIdToTagTable[i2] == tag) index = i2;

  return index;
}

final Uint16List _languageTagToId_hashTable1 = Uint16List.fromList(const <int>[
  0,
  0,
  0,
  448,
  0,
  438,
  549,
  146,
  0,
  332,
  0,
  0,
  0,
  498,
  0,
  572,
  478,
  0,
  190,
  410,
  387,
  271,
  0,
  0,
  265,
  430,
  46,
  0,
  0,
  596,
  0,
  585,
  0,
  0,
  346,
  232,
  480,
  293,
  390,
  286,
  0,
  0,
  82,
  0,
  0,
  472,
  0,
  50,
  0,
  0,
  0,
  216,
  100,
  0,
  244,
  0,
  151,
  0,
  0,
  89,
  65,
  0,
  0,
  30,
  135,
  263,
  210,
  53,
  0,
  217,
  0,
  43,
  0,
  12,
  579,
  114,
  132,
  0,
  0,
  198,
  536,
  0,
  237,
  563,
  136,
  211,
  0,
  0,
  0,
  0,
  0,
  0,
  142,
  423,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  192,
  0,
  466,
  0,
  376,
  164,
  0,
  399,
  447,
  122,
  40,
  364,
  226,
  0,
  0,
  586,
  347,
  328,
  0,
  196,
  0,
  131,
  84,
  0,
  0,
  403,
  371,
  55,
  126,
  0,
  0,
  629,
  582,
  507,
  0,
  0,
  0,
  0,
  458,
  0,
  6,
  0,
  544,
  565,
  0,
  434,
  0,
  274,
  298,
  0,
  0,
  0,
  0,
  154,
  249,
  0,
  0,
  396,
  504,
  0,
  0,
  0,
  0,
  0,
  0,
  276,
  383,
  79,
  474,
  0,
  157,
  440,
  341,
  518,
  0,
  0,
  0,
  0,
  577,
  623,
  0,
  479,
  302,
  0,
  67,
  449,
  0,
  0,
  273,
  149,
  0,
  344,
  520,
  0,
  427,
  0,
  0,
  0,
  0,
  349,
  0,
  7,
  386,
  0,
  0,
  61,
  452,
  0,
  0,
  0,
  56,
  127,
  21,
  0,
  0,
  105,
  424,
  0,
  202,
  0,
  395,
  0,
  0,
  0,
  456,
  490,
  0,
  0,
  0,
  405,
  556,
  614,
  339,
  372,
  469,
  607,
  0,
  208,
  0,
  188,
  14,
  115,
  0,
  0,
  0,
  72,
  0,
  0,
  0,
  0,
  385,
  375,
  0,
  0,
  52,
  218,
  0,
  167,
  107,
  102,
  358,
  116,
  484,
  0,
  75,
  0,
  193,
  68,
  166,
  0,
  562,
  0,
  0,
  400,
  0,
  0,
  108,
  206,
  516,
  546,
  0,
  485,
  0,
  352,
  0,
  499,
  0,
  454,
  5,
  64,
  0,
  0,
  0,
  272,
  0,
  0,
  0,
  0,
  0,
  508,
  0,
  0,
  0,
  0,
  309,
  113,
  9,
  0,
  0,
  96,
  0,
  435,
  0,
  212,
  0,
  160,
  0,
  191,
  0,
  0,
  0,
  0,
  106,
  422,
  32,
  0,
  0,
  0,
  300,
  225,
  0,
  0,
  165,
  560,
  163,
  0,
  0,
  444,
  343,
  45,
  169,
  189,
  363,
  0,
  0,
  13,
  0,
  241,
  0,
  194,
  292,
  130,
  0,
  245,
  531,
  463,
  0,
  0,
  90,
  49,
  20,
  517,
  147,
  215,
  143,
  0,
  354,
  0,
  481,
  229,
  322,
  0,
  239,
  3,
  0,
  316,
  57,
  555,
  0,
  0,
  155,
  47,
  19,
  42,
  591,
  248,
  11,
  186,
  327,
  0,
  199,
  492,
  0,
  0,
  569,
  236,
  0,
  0,
  541,
  0,
  25,
  124,
  15,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  325,
  73,
  0,
  0,
  0,
  0,
  0,
  0,
  59,
  0,
  398,
  446,
  519,
  0,
  0,
  255,
  311,
  0,
  578,
  502,
  0,
  455,
  139,
  240,
  584,
  287,
  213,
  2,
  0,
  0,
  0,
  0,
  172,
  0,
  0,
  628,
  16,
  0,
  77,
  0,
  603,
  330,
  112,
  0,
  0,
  571,
  0,
  60,
  222,
  0,
  0,
  429,
  559,
  0,
  0,
  587,
  511,
  0,
  0,
  331,
  187,
  0,
  0,
  0,
  182,
  0,
  70,
  618,
  0,
  275,
  0,
  161,
  374,
  58,
  439,
  22,
  340,
  0,
  0,
  426,
  34,
  542,
  576,
  0,
  0,
  0,
  0,
  177,
  0,
  281,
  0,
  617,
  529,
  0,
  0,
  0,
  258,
  0,
  144,
  515,
  0,
  361,
  0,
  0,
  305,
  0,
  0,
  453,
  537,
  0,
  62,
  0,
  0,
  80,
  243,
  0,
  0,
  0,
  0,
  583,
  117,
  0,
  0,
  432,
  0,
  0,
  0,
  0,
  92,
  0,
  0,
  223,
  175,
  0,
  0,
  593,
  0,
  0,
  48,
  512,
  118,
  250,
  0,
  0,
  443,
  505,
  0,
  0,
  299,
  0,
  0,
  389,
  0,
  0,
  162,
  134,
  543,
  0,
  0,
  461,
  581,
  433,
  203,
  35,
  357,
  0,
  0,
  0,
  0,
  0,
  227,
  0,
  282,
  0,
  0,
  380,
  267,
  525,
  552,
  123,
  0,
  205,
  0,
  120,
  0,
  580,
  351,
  0,
  394,
  296,
  633,
  413,
  0,
  63,
  381,
  0,
  314,
  24,
  554,
  0,
  608,
  0,
  0,
  17,
  0,
  459,
  0,
  0,
  0,
  179,
  138,
  181,
  477,
  178,
  224,
  0,
  0,
  0,
  0,
  373,
  345,
  0,
  337,
  119,
  44,
  141,
  0,
  0,
  506,
  200,
  0,
  97,
  494,
  0,
  238,
  319,
  0,
  475,
  0,
  158,
  0,
  0,
  342,
  0,
  0,
  204,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  284,
  599,
  0,
  609,
  370,
  0,
  0,
  0,
  588,
  256,
  0,
  39,
  99,
  0,
  36,
  0,
  150,
  391,
  76,
  88,
  436,
  0,
  535,
  589,
  0,
  262,
  0,
  0,
  570,
  257,
  0,
  41,
  366,
  0,
  0,
  125,
  231,
  0,
  0,
  66,
  0,
  83,
  0,
  0,
  0,
  0,
  527,
  0,
  367,
  0,
  0,
  252,
  0,
  0,
  0,
  33,
  0,
  0,
  324,
  137,
  514,
  540,
  0,
  388,
  280,
  0,
  406,
  377,
  133,
  0,
  214,
  0,
  0,
  254,
  482,
  38,
  0,
  0,
  233,
  303,
  195,
  294,
  611,
  0,
  0,
  0,
  534,
  312,
  54,
  0,
  521,
  338,
  111,
  0,
  153,
  101,
  355,
  246,
  329,
  0,
  0,
  0,
  0,
  489,
  0,
  0,
  174,
  0,
  264,
  428,
  269,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  501,
  29,
  228,
  95,
  0,
  0,
  0,
  414,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  417,
  392,
  0,
  278,
  0,
  412,
  219,
  0,
  378,
  0,
  0,
  0,
  170,
  510,
  0,
  626,
  103,
  0,
  0,
  348,
  304,
  197,
  4,
  0,
  0,
  488,
  464,
  0,
  404,
  0,
  23,
  260,
  0,
  0,
  176,
  104,
  0,
  0,
  201,
  308,
  0,
  8,
  419,
  0,
  91,
  0,
  279,
  317,
  0,
  0,
  0,
  0,
  0,
  606,
  437,
  0,
  0,
  0,
  0,
  0,
  31,
  209,
  575,
  416,
  71,
  0,
  290,
  0,
  0,
  384,
  27,
  0,
  0,
  441,
  0,
  0,
  0,
  81,
  0,
  0,
  0,
  98,
  326,
  74,
  180,
  0,
  0,
  411,
  568,
  129,
  173,
  0,
  266,
  0,
  0,
  0,
  0,
  550,
  462,
  0,
  0,
  503,
  350,
  602,
  0,
  148,
  0,
  0,
  85,
  600,
  0,
  26,
  0,
  128,
  51,
  207,
  0,
  0,
  0,
  253,
  365,
  0,
  0,
  0,
  0,
  574,
  0,
  93,
  0,
  601,
  450,
  1,
  0,
  533,
  78,
  0,
  0,
  0,
  0,
  145,
  0,
  360,
  0,
  184,
  0,
  0,
  0,
  493,
  0,
  0,
  0,
  277,
  0,
  28,
  0,
  0,
  0,
  369,
  285,
  0,
  168,
  0,
  625,
  0,
  0,
  0,
  0,
  0,
  630,
  291,
  0,
  283,
  0,
  0,
  0,
  268,
  0,
  242,
  171,
  0,
  0,
  140,
  0,
  0,
  0,
  353,
  306,
  457,
  0,
  0,
  289,
  87,
  221,
  564,
  0,
  0,
  0,
  261,
  0,
  0,
  121,
  18,
  336,
  0,
  247,
  359,
  185,
  230,
  10,
  234,
  94,
  0,
  69,
  318,
  0,
]);

final Uint16List _languageTagToId_hashTable2 = Uint16List.fromList(const <int>[
  0,
  0,
  627,
  313,
  0,
  335,
  0,
  408,
  0,
  595,
  0,
  0,
  0,
  0,
  321,
  0,
  415,
  0,
  0,
  613,
  471,
  0,
  483,
  0,
  0,
  0,
  532,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  526,
  0,
  0,
  0,
  0,
  0,
  0,
  270,
  0,
  0,
  86,
  0,
  451,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  597,
  0,
  0,
  0,
  0,
  0,
  624,
  0,
  0,
  0,
  0,
  0,
  530,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  539,
  497,
  323,
  0,
  159,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  598,
  620,
  183,
  523,
  0,
  0,
  0,
  0,
  0,
  0,
  402,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  513,
  0,
  470,
  0,
  407,
  0,
  251,
  0,
  0,
  0,
  612,
  465,
  0,
  0,
  592,
  409,
  0,
  0,
  0,
  0,
  491,
  0,
  0,
  109,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  558,
  379,
  0,
  0,
  0,
  619,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  528,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  310,
  0,
  0,
  594,
  0,
  0,
  288,
  0,
  0,
  356,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  500,
  259,
  0,
  0,
  553,
  0,
  0,
  0,
  397,
  0,
  545,
  0,
  0,
  0,
  0,
  0,
  0,
  382,
  0,
  0,
  0,
  420,
  0,
  605,
  152,
  0,
  0,
  616,
  0,
  37,
  561,
  0,
  0,
  0,
  295,
  0,
  476,
  362,
  0,
  0,
  0,
  487,
  538,
  0,
  0,
  0,
  0,
  0,
  524,
  156,
  547,
  0,
  0,
  0,
  509,
  0,
  0,
  0,
  0,
  0,
  301,
  220,
  0,
  0,
  0,
  0,
  467,
  334,
  610,
  567,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  431,
  0,
  320,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  393,
  0,
  0,
  0,
  0,
  401,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  621,
  0,
  0,
  0,
  0,
  0,
  573,
  473,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  557,
  297,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  110,
  551,
  0,
  445,
  0,
  460,
  0,
  0,
  0,
  0,
  0,
  425,
  0,
  368,
  0,
  0,
  0,
  0,
  590,
  0,
  0,
  0,
  0,
  632,
  0,
  0,
  495,
  0,
  0,
  0,
  0,
  442,
  0,
  0,
  0,
  0,
  0,
  0,
  566,
  468,
  0,
  0,
  0,
  0,
  631,
  522,
  0,
  0,
  0,
  333,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  421,
  548,
  622,
  235,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  307,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  604,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  315,
  0,
  0,
  0,
  0,
  486,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  418,
  0,
  0,
  615,
  0,
  0,
  0,
  0,
  496,
  0,
  0,
  0,
  0,
]);

/// `language_tag_to_id()`.
int languageTagToId(int tag) {
  final int h1 = ((tag * 78747468) & 0xFFFFFFFF) >> 22;
  final int h2 = ((tag * 3168659) & 0xFFFFFFFF) >> 23;

  final int i1 = _languageTagToId_hashTable1[h1];
  final int i2 = _languageTagToId_hashTable2[h2];

  int index = 0xFFFFFFFF;

  if (languageIdToTagTable[i1] == tag) index = i1;

  if (languageIdToTagTable[i2] == tag) index = i2;

  return index;
}

final Uint8List _featureTagToId_hashTable1 = Uint8List.fromList(const <int>[
  30,
  0,
  40,
  160,
  50,
  0,
  60,
  0,
  70,
  225,
  80,
  0,
  90,
  0,
  100,
  0,
  110,
  193,
  120,
  0,
  204,
  144,
  23,
  156,
  33,
  0,
  43,
  0,
  53,
  186,
  63,
  139,
  73,
  0,
  83,
  163,
  93,
  137,
  103,
  184,
  113,
  166,
  197,
  145,
  207,
  0,
  27,
  143,
  37,
  175,
  47,
  0,
  57,
  129,
  67,
  0,
  77,
  0,
  87,
  168,
  97,
  0,
  107,
  135,
  117,
  240,
  201,
  0,
  211,
  0,
  0,
  124,
  0,
  142,
  149,
  0,
  0,
  190,
  0,
  15,
  146,
  0,
  0,
  126,
  0,
  3,
  0,
  0,
  0,
  154,
  205,
  127,
  24,
  136,
  34,
  13,
  44,
  8,
  54,
  20,
  64,
  12,
  74,
  170,
  84,
  234,
  94,
  133,
  104,
  191,
  114,
  0,
  198,
  11,
  208,
  226,
  28,
  0,
  38,
  9,
  48,
  0,
  58,
  233,
  68,
  10,
  78,
  182,
  88,
  231,
  98,
  0,
  108,
  0,
  118,
  0,
  202,
  0,
  212,
  237,
  31,
  187,
  41,
  0,
  51,
  150,
  61,
  125,
  71,
  0,
  81,
  0,
  91,
  235,
  101,
  134,
  111,
  123,
  0,
  219,
  0,
  128,
  25,
  158,
  35,
  0,
  45,
  0,
  55,
  0,
  65,
  0,
  75,
  130,
  85,
  161,
  95,
  2,
  105,
  229,
  115,
  0,
  199,
  222,
  209,
  131,
  29,
  220,
  39,
  7,
  49,
  195,
  59,
  138,
  69,
  221,
  79,
  173,
  89,
  1,
  99,
  0,
  109,
  0,
  119,
  153,
  203,
  188,
  22,
  192,
  32,
  6,
  42,
  174,
  52,
  0,
  62,
  14,
  72,
  0,
  82,
  179,
  92,
  183,
  102,
  224,
  112,
  194,
  0,
  0,
  206,
  0,
  26,
  122,
  36,
  152,
  46,
  5,
  56,
  172,
  66,
  155,
  76,
  17,
  86,
  4,
  96,
  0,
  106,
  140,
  116,
  0,
  200,
  0,
  210,
  0,
]);

final Uint8List _featureTagToId_hashTable2 = Uint8List.fromList(const <int>[
  230,
  0,
  213,
  214,
  215,
  16,
  0,
  147,
  0,
  0,
  0,
  162,
  178,
  0,
  167,
  238,
  169,
  0,
  0,
  0,
  217,
  0,
  0,
  227,
  159,
  132,
  232,
  157,
  181,
  0,
  223,
  18,
  165,
  19,
  218,
  185,
  121,
  0,
  0,
  0,
  0,
  176,
  0,
  141,
  0,
  0,
  216,
  189,
  236,
  196,
  177,
  180,
  148,
  164,
  0,
  171,
  0,
  228,
  0,
  0,
  239,
  21,
  0,
  151,
]);

/// `feature_tag_to_id()`.
int featureTagToId(int tag) {
  final int h1 = ((tag * 1174536694) & 0xFFFFFFFF) >> 24;
  final int h2 = ((tag * 46218148) & 0xFFFFFFFF) >> 26;

  final int i1 = _featureTagToId_hashTable1[h1];
  final int i2 = _featureTagToId_hashTable2[h2];

  int index = 0xFFFFFFFF;

  if (featureIdToTagTable[i1] == tag) index = i1;

  if (featureIdToTagTable[i2] == tag) index = i2;

  return index;
}

final Uint8List _baselineTagToId_hash_table = Uint8List.fromList(const <int>[
  0,
  1,
  5,
  0,
  3,
  4,
  0,
  0,
  0,
  2,
  0,
  0,
  8,
  0,
  7,
  6,
]);

/// `baseline_tag_to_id()`.
int baselineTagToId(int tag) {
  final int h1 = ((tag * 3145789) & 0xFFFFFFFF) >> 28;
  final int i1 = _baselineTagToId_hash_table[h1];
  int index = 0xFFFFFFFF;

  if (baselineIdToTagTable[i1] == tag) index = i1;

  return index;
}

final Uint8List _variationTagToId_hash_table = Uint8List.fromList(const <int>[
  0,
  0,
  0,
  3,
  4,
  2,
  1,
  0,
]);

/// `variation_tag_to_id()`.
int variationTagToId(int tag) {
  final int h1 = ((tag * 119) & 0xFFFFFFFF) >> 29;
  final int i1 = _variationTagToId_hash_table[h1];
  int index = 0xFFFFFFFF;

  if (variationIdToTagTable[i1] == tag) index = i1;

  return index;
}

/// `kInvalidFeatureBitId`.
const int kInvalidFeatureBitId = 63;

/// `FeatureInfo` packed like upstream's bit-field byte: bit 0 is
/// `enabled_by_default`, bit 1 `user_control` and bits 2-7 `bit_id`.
extension type const FeatureInfo(int bits) {
  int get enabledByDefault => bits & 0x1;
  int get userControl => (bits >> 1) & 0x1;
  int get bitId => bits >> 2;
  bool get hasBitId => bitId != kInvalidFeatureBitId;
}

/// `feature_info_table` (kFeatureIdCount + 1 entries; the last one is
/// used for unknown features).
final Uint8List _featureInfoData = Uint8List.fromList(const <int>[
  252,
  252,
  252,
  252,
  254,
  252,
  252,
  252,
  252,
  254,
  254,
  254,
  254,
  252,
  252,
  254,
  252,
  7,
  10,
  15,
  254,
  252,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  252,
  18,
  22,
  252,
  26,
  30,
  252,
  252,
  252,
  252,
  34,
  38,
  252,
  252,
  42,
  46,
  254,
  254,
  254,
  254,
  50,
  252,
  252,
  252,
  54,
  254,
  254,
  254,
  254,
  59,
  254,
  63,
  252,
  66,
  252,
  252,
  252,
  252,
  252,
  252,
  254,
  252,
  252,
  254,
  254,
  252,
  252,
  70,
  255,
  74,
  254,
  78,
  82,
  254,
  254,
  252,
  252,
  252,
  252,
  254,
  254,
  254,
  252,
  252,
  252,
  252,
  254,
  252,
  252,
  86,
  253,
  254,
  254,
  252,
  90,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  254,
  252,
  252,
  94,
  98,
  254,
  102,
  252,
  106,
  110,
  254,
  254,
  114,
  116,
  252,
  252,
  252,
  254,
  252,
  254,
  122,
  254,
  254,
  254,
  126,
  252,
]);

/// `feature_info_table[id]`.
FeatureInfo featureInfoTable(int id) => FeatureInfo(_featureInfoData[id]);

/// `feature_bit_id_to_feature_id_table`.
final Uint8List featureBitIdToFeatureIdTable = Uint8List.fromList(const <int>[
  12,
  17,
  18,
  19,
  122,
  123,
  125,
  126,
  131,
  132,
  135,
  136,
  141,
  145,
  150,
  152,
  154,
  168,
  170,
  172,
  173,
  190,
  195,
  219,
  220,
  222,
  224,
  225,
  228,
  229,
  236,
  240,
]);

/// `feature_bit_id_to_feature_id()`.
int featureBitIdToFeatureId(int bitId) {
  assert(bitId < 32);
  return featureBitIdToFeatureIdTable[bitId];
}

/// `feature_id_to_feature_bit_id()`.
int featureIdToFeatureBitId(int featureId) {
  assert(featureId < kFeatureIdCount);
  return featureInfoTable(featureId).bitId;
}

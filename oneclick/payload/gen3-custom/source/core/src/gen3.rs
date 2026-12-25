// SPDX-License-Identifier: MIT
//! Opt-in volatile software PCIe Gen3 x16 / RT-core / +2 SM unlock for TU106 CMP 40HX.
//!
//! Mirrors `linux/preboot/kernel/unlock.c` (`tu_unlock_gen3`) and
//! `linux/preboot/firmware/prepare.py` (`audit_payload`):
//! - Never writes `FUSE_WDATA` (`0x02100c`) or issues `CMD_WRITE`.
//! - Uses the 7-gate display/PMGR PLM payload (the 3 Gen3 gates plus
//!   `FLOORSWEEP`, `E5C4`, `E2B0` and `E2B4`).
//! - Resenses Row 0/1 with `DEBUGCTRL` bit 5 set (`0x20`) to clear
//!   `DISABLE_SW_OVERRIDE`, restores all non-masked shadows under
//!   `EN_SW_OVERRIDE = 1` (skipping `0xbadf*` and `0xffffffff`), returns SEC2
//!   and GSP to production mode (`SCP_CTL_STAT.DEBUG_MODE == 0`), clears the
//!   three Gen3 disable fuse shadows (`0x021250`, `0x02157c`, `0x021580`),
//!   enables `OPT_SM_TTU_EN` (`0x021168`) for the RT cores, clears all seven
//!   `OPT_SM_SPEED_SELECT_*` shadows (`0x0217d4..0x0217ec`), clears only the
//!   non-defective/non-CP-disabled TPC disable shadows (`0x021760..0x021768`)
//!   for +2 SM (36 SMs on healthy dies, defective TPCs stay disabled),
//!   optionally swaps the PCI Device ID to RTX 2070 (`0x1f07`, 36 SM) or
//!   RTX 2060 SUPER (`0x1f06`, 34 SM) via the volatile DEVID fuse shadows,
//!   clears the volatile display fuse shadows (`0x0215d8`, `0x02124c`,
//!   `0x02137c`, `0x021804`, `0x021808`) for the display probe (left cleared
//!   for OS handoff), applies Gen3 XVE/XP_PL/XP3G policy, seeds
//!   `LnkCtl2.TLS = 3`, and closes all seven PLM gates before OS handoff.
use crate::{
    gen2::{self, Device, Io as Gen2Io, ReadIo as Gen2ReadIo},
    metadata::PAYLOAD_BYTES,
    options::has_load_option,
    sha256,
    state::{Control, Snapshot},
    transaction::reg,
};

pub const GATE_COUNT: usize = 7;
pub const FUSE_SHADOW_START: u32 = 0x0002_1100;
pub const FUSE_SHADOW_COUNT: usize = (0x0002_2000 - FUSE_SHADOW_START as usize) / 4;

pub const FUSE_CTRL: u32 = 0x0002_1000;
pub const FUSE_WDATA: u32 = 0x0002_100c;
pub const FUSE_PRIV2INTFC: u32 = 0x0002_1028;
pub const FUSE_EN_SW_OVERRIDE: u32 = 0x0002_1040;
pub const FUSE_DEBUGCTRL: u32 = 0x0002_1060;
pub const FUSE_FLOORSWEEP_PLM: u32 = 0x0002_10dc;
pub const FUSE_OPT_PLM: u32 = 0x0002_10fc;
pub const FUSE_OPT_SM_TTU_EN: u32 = 0x0002_1168;
pub const FUSE_OPT_SEC_UPHY_WR_SECURE: u32 = 0x0002_11a4;
pub const FUSE_OPT_DISPLAY_DISABLE_CP: u32 = 0x0002_124c;
pub const FUSE_OPT_DISABLE_GEN3_SPEED: u32 = 0x0002_1250;
pub const FUSE_OPT_TMDS_CAL_VALID: u32 = 0x0002_12b0;
pub const FUSE_OPT_HDMI_DISABLE: u32 = 0x0002_1318;
pub const FUSE_OPT_DISPLAY_DISABLE: u32 = 0x0002_137c;
pub const FUSE_OPT_DISP_HEAD_DISABLE: u32 = 0x0002_1418;
pub const FUSE_OPT_PRIV_SEC_EN: u32 = 0x0002_1434;
pub const FUSE_OPT_PCIE_DEVIDA: u32 = 0x0002_14d8;
pub const FUSE_OPT_PCIE_DEVIDB: u32 = 0x0002_156c;
pub const FUSE_OPT_DISP_MST_CLONE: u32 = 0x0002_14e4;
pub const FUSE_OPT_PCIE_BOOT_GEN23_DIS: u32 = 0x0002_157c;
pub const FUSE_OPT_PCIE_BOOT_GEN3_DIS: u32 = 0x0002_1580;
pub const FUSE_OPT_DEVID_SW_OVR_DIS: u32 = 0x0002_1584;
pub const FUSE_OPT_SEC_FS_WR_SECURE: u32 = 0x0002_1598;
pub const FUSE_OPT_DISPLAY_DEFECTIVE: u32 = 0x0002_15d8;
pub const FUSE_OPT_GSP_DEBUG_DIS: u32 = 0x0002_174c;
pub const FUSE_OPT_SEC_DISPPLL_WR_SECURE: u32 = 0x0002_1bf8;
pub const FUSE_CTRL_OPT_DISPLAY: u32 = 0x0002_1804;
pub const FUSE_CTRL_OPT_DISP_HEAD: u32 = 0x0002_1808;
pub const FUSE_STATUS_OPT_DISPLAY: u32 = 0x0002_1c04;
pub const FUSE_STATUS_OPT_DISP_HEAD: u32 = 0x0002_1c08;

// RT/TTU and +2 SM (non-defective TPC) selectors, same family as the Gen3 shadows.
pub const FUSE_OPT_TPC_GPC0_DISABLE: u32 = 0x0002_1760;
pub const FUSE_OPT_TPC_GPC1_DISABLE: u32 = 0x0002_1764;
pub const FUSE_OPT_TPC_GPC2_DISABLE: u32 = 0x0002_1768;
pub const FUSE_OPT_TPC_GPC0_DEFECTIVE: u32 = 0x0002_15c8;
pub const FUSE_OPT_TPC_GPC1_DEFECTIVE: u32 = 0x0002_1508;
pub const FUSE_OPT_TPC_GPC2_DEFECTIVE: u32 = 0x0002_150c;
pub const FUSE_OPT_TPC_GPC0_DISABLE_CP: u32 = 0x0002_1230;
pub const FUSE_OPT_TPC_GPC1_DISABLE_CP: u32 = 0x0002_1504;
pub const FUSE_OPT_TPC_GPC2_DISABLE_CP: u32 = 0x0002_15f4;
pub const FUSE_CTRL_OPT_TPC_GPC0: u32 = 0x0002_1838;
pub const FUSE_STATUS_OPT_TPC_GPC0: u32 = 0x0002_1c38;
pub const FUSE_OPT_SM_SPEED_SELECT_START: u32 = 0x0002_17d4;
pub const FUSE_OPT_SM_SPEED_SELECT_COUNT: usize = 7;
pub const TU106_GPC_COUNT: usize = 3;
pub const TU106_TPC_PER_GPC: u32 = 6;
pub const TU106_TPC_MASK: u32 = (1 << TU106_TPC_PER_GPC) - 1;
pub const TU106_DEVIDA_RTX2060S: u32 = 0x1f06;
pub const TU106_DEVIDA_RTX2070: u32 = 0x1f07;
pub const XVE_ID: u32 = 0x0008_8000;

pub const PMC_ENABLE: u32 = 0x0000_0200;
pub const PMC_ENABLE_PDISP: u32 = 1 << 30;
pub const PDISP_FE_CLASSES: u32 = 0x0061_0000;
pub const PDISP_FE_IP_VER: u32 = 0x0061_0018;
pub const PDISP_FE_HW_SYS_CAP: u32 = 0x0061_0060;
pub const PDISP_FE_HW_SYS_CAPB: u32 = 0x0061_0064;
pub const PDISP_FE_SW_SYS_CAP: u32 = 0x0064_0000;
pub const PDISP_CMGR_UPHY_CTL: u32 = 0x0061_171c;
pub const PDISP_CMGR_UPHY_SEC_PLM: u32 = 0x0061_1744;
pub const PDISP_CMGR_UPHY_SEC_PARAM: u32 = 0x0061_1748;
pub const PDISP_CMGR_UPHY_SEC_DATA: u32 = 0x0061_1750;
pub const PDISP_CMGR_UPHY_CFG_CTRL: u32 = 0x0061_1754;
pub const PDISP_CMGR_UPHY_CFG_STATUS: u32 = 0x0061_1758;
pub const PDISP_SOR0_CAP: u32 = 0x0061_c000;
pub const PDISP_SOR1_CAP: u32 = 0x0061_c800;
pub const PDISP_SOR2_CAP: u32 = 0x0061_d000;
pub const PDISP_SOR3_CAP: u32 = 0x0061_d800;

pub const PMGR_DP_AUX_COUNT: usize = 7;
pub const PMGR_DP_AUX_STRIDE: u32 = 80;
pub const PMGR_DP_AUXDATA_WRITE_W0_BASE: u32 = 0x0000_d930;
pub const PMGR_DP_AUXDATA_READ_W0_BASE: u32 = 0x0000_d940;
pub const PMGR_DP_AUXDATA_READ_W1_BASE: u32 = 0x0000_d944;
pub const PMGR_DP_AUXDATA_READ_W2_BASE: u32 = 0x0000_d948;
pub const PMGR_DP_AUXDATA_READ_W3_BASE: u32 = 0x0000_d94c;
pub const PMGR_DP_AUXADDR_BASE: u32 = 0x0000_d950;
pub const PMGR_DP_AUXCTL_BASE: u32 = 0x0000_d954;
pub const PMGR_DP_AUXSTAT_BASE: u32 = 0x0000_d958;
pub const PMGR_HPD_IRQ_CONFIG_BASE: u32 = 0x0000_d968;
pub const PMGR_DP_AUX_CONFIG_BASE: u32 = 0x0000_d96c;
pub const PMGR_HYBRID_PADCTL_BASE: u32 = 0x0000_d970;
pub const PMGR_HYBRID_SPARE_BASE: u32 = 0x0000_d97c;

// Exact Asus RTX 2070 (TU106) 66-write UPHY calibration sequence from ROM @ 0x7594
const RTX_UPHY_CFG_SEQ: [u32; 66] = [
    0x8003_0000, 0x8004_0000, 0x8005_100c, 0x8006_000a, 0x8007_000f, 0x8008_0030, 0x8009_2001,
    0x800a_182b, 0x800b_1829, 0x800d_6454, 0x800e_6454, 0x8024_0710, 0x8025_0710, 0x8026_0710,
    0x8101_000f, 0x8106_0301, 0x8107_0101, 0x8108_0112, 0x810a_2215, 0x810b_2215, 0x810c_2222,
    0x810d_2222, 0x8120_8000, 0x8137_0022, 0x8138_0022, 0x814a_2001, 0x814b_3001, 0x8167_0633,
    0x8168_00b7, 0x81e4_0120, 0x81e5_0120, 0x81e8_0002, 0x81e9_0002, 0x8203_0000, 0x8204_0000,
    0x8205_1014, 0x8206_1014, 0x8207_1014, 0x8208_0031, 0x8209_20c1, 0x820a_1841, 0x820b_182b,
    0x820d_6454, 0x820e_6454, 0x8224_0620, 0x8225_0620, 0x8226_0620, 0x8301_000f, 0x8306_0133,
    0x8307_0130, 0x830a_2207, 0x830b_2214, 0x830c_2221, 0x830d_2232, 0x830e_2400, 0x8320_8000,
    0x8337_0022, 0x8338_0022, 0x834a_2001, 0x834b_2001, 0x8367_0633, 0x8368_00b7, 0x83e4_0120,
    0x83e5_0120, 0x83e8_0002, 0x83e9_0002,
];

pub const FUSE_DEBUGCTRL_SENSE_ZERO: u32 = 0x20;
pub const FUSE_CTRL_CMD_SENSE_CTRL: u32 = 3;
pub const FUSE_CTRL_CMD_MASK: u32 = 3;
pub const FUSE_CTRL_STATE_MASK: u32 = 0x1f << 16;
pub const FUSE_CTRL_STATE_IDLE: u32 = 4 << 16;

pub const SEC2_SCP_CTL_STAT: u32 = 0x0084_0408;
pub const GSP_SCP_CTL_STAT: u32 = 0x0011_0408;
pub const SCP_CTL_STAT_DEBUG_MODE: u32 = 1 << 20;

pub const XVE_LINK_CAP: u32 = 0x0008_8084;
pub const XVE_LINK_CAP2: u32 = 0x0008_80a4;
pub const XVE_PRIV_MISC1: u32 = 0x0008_841c;
pub const XVE_VSEC_DEVICE: u32 = 0x0008_860c;
pub const XVE_VSEC_HIERARCHY: u32 = 0x0008_8610;
pub const XP_LINK_CFG0: u32 = 0x0008_c040;
pub const XP_PL_LINK_RATE: u32 = 0x0008_c1c0;
pub const XP_PL_CYA0: u32 = 0x0008_c2c0;
pub const XP3G_STATUS0: u32 = 0x0008_e100;
pub const XP3G_OVR0: u32 = 0x0008_e110;
pub const XP3G_VAL0: u32 = 0x0008_e120;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Gate {
    pub addr: u32,
    pub canonical_closed: u32,
    pub name: &'static str,
}

pub const GATES: [Gate; GATE_COUNT] = [
    Gate {
        addr: 0x0002_10e0,
        canonical_closed: 0xffff_ff8f,
        name: "DEBUGCTRL_PLM",
    },
    Gate {
        addr: 0x0008_8ab4,
        canonical_closed: 0xffff_ff8f,
        name: "XVE_B_PLM",
    },
    Gate {
        addr: 0x0008_e1b0,
        canonical_closed: 0xffff_ff8f,
        name: "XP3G_PLM0",
    },
    Gate {
        addr: 0x0002_10dc,
        canonical_closed: 0xffff_ff8f,
        name: "FLOORSWEEP_PLM",
    },
    Gate {
        addr: 0x0000_e5c4,
        canonical_closed: 0xffff_ffcf,
        name: "PMGR_E5C8_PLM",
    },
    Gate {
        addr: 0x0000_e2b0,
        canonical_closed: 0xffff_ffcc,
        name: "PMGR_E2B0_PLM",
    },
    Gate {
        addr: 0x0000_e2b4,
        canonical_closed: 0xffff_ffcf,
        name: "PMGR_E2B4_PLM",
    },
];

/// Exact SHA-256 of the 7-gate display-probe payload (3 Gen3 + FLOORSWEEP + E5C4 + E2B0 + E2B4).
pub const GEN3_PAYLOAD_SHA256: [u8; 32] = [
    0x15, 0xe7, 0x2e, 0x1a, 0xcb, 0x21, 0x2e, 0x7c, 0xab, 0x73, 0xb1, 0xdb, 0xaa, 0x68, 0x1f, 0xe7,
    0xf8, 0x61, 0x97, 0xd6, 0xeb, 0x93, 0xdf, 0x9a, 0x1c, 0xf3, 0x42, 0x08, 0xe1, 0xda, 0xb3, 0xd1,
];

const AUDIT_PREV_OFFSET: usize = 0xbc0c;
const AUDIT_TAIL_OFFSET: usize = 0xbc3c;
const AUDIT_TAIL_END: usize = 0xbcb0;
const AUDIT_BLOCK_STRIDE: usize = 0x30;
const AUDIT_PREV_BLOCK: [u32; 12] = [
    0xff, 0xcbd, 0x10aa, 0xcbd, 0, 0, 0, 0x84_03c4, 0xcbd, 0x1f89, 0, 0,
];
const AUDIT_TAIL: [u32; 29] = [
    0x0, 0xcbd, 0x10aa, 0x5ff, 0, 0, 0, 0x8e18, 0xc2, 0, 0, 0xcbd, 0xd27, 0, 0, 0, 0, 0, 0, 0,
    0xcbd, 0xcbd, 0, 0, 0, 0, 0xcbd, 0x1cdd, 0x7c43,
];

pub fn file_policy(bytes: &[u8]) -> Option<bool> {
    match bytes {
        b"CMP40HX_GEN3_V1=1\n" => Some(true),
        b"CMP40HX_GEN3_V1=0\n" => Some(false),
        _ => None,
    }
}

pub fn requested(options: &[u8], file_policy: Option<bool>) -> bool {
    if has_load_option(options, "nogen3") || has_load_option(options, "--no-gen3") {
        return false;
    }
    if has_load_option(options, "--experimental-gen3") {
        return true;
    }
    file_policy.unwrap_or(true)
}

pub fn devid_file_policy(bytes: &[u8]) -> Option<bool> {
    match bytes {
        b"CMP40HX_DEVID_SWAP_V1=1\n" => Some(true),
        b"CMP40HX_DEVID_SWAP_V1=0\n" => Some(false),
        _ => None,
    }
}

pub fn devid_swap_requested(options: &[u8], file_policy: Option<bool>) -> bool {
    if has_load_option(options, "nodevid-swap") || has_load_option(options, "--no-devid-swap") {
        return false;
    }
    if has_load_option(options, "devid-swap") || has_load_option(options, "--devid-swap") {
        return true;
    }
    file_policy.unwrap_or(false)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum PayloadError {
    HandshakeMismatch,
    TailMismatch,
    DigestMismatch,
}

fn read_u32_le(buf: &[u8], offset: usize) -> u32 {
    u32::from_le_bytes([
        buf[offset],
        buf[offset + 1],
        buf[offset + 2],
        buf[offset + 3],
    ])
}

fn write_u32_le(buf: &mut [u8], offset: usize, value: u32) {
    buf[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
}

/// Derive the 7-gate display/Gen3 payload in-place from the validated stock FULL payload
/// and verify its exact SHA-256 digest before DMA staging.
pub fn apply_gate_payload(buf: &mut [u8; PAYLOAD_BYTES]) -> Result<(), PayloadError> {
    for (index, &expected) in AUDIT_PREV_BLOCK.iter().enumerate() {
        if read_u32_le(buf, AUDIT_PREV_OFFSET + index * 4) != expected {
            return Err(PayloadError::HandshakeMismatch);
        }
    }
    for (index, &expected) in AUDIT_TAIL.iter().enumerate() {
        if read_u32_le(buf, AUDIT_TAIL_OFFSET + index * 4) != expected {
            return Err(PayloadError::TailMismatch);
        }
    }
    let mut tail = [0u8; AUDIT_TAIL_END - AUDIT_TAIL_OFFSET];
    tail.copy_from_slice(&buf[AUDIT_TAIL_OFFSET..AUDIT_TAIL_END]);

    let mut offset = AUDIT_TAIL_OFFSET;
    for gate in GATES {
        let block = [
            0xffff_ffffu32,
            0xcbd,
            0x10aa,
            0xcbd,
            0,
            0,
            0,
            gate.addr,
            0xcbd,
            0x1f89,
            0,
            0,
        ];
        for (index, word) in block.into_iter().enumerate() {
            write_u32_le(buf, offset + index * 4, word);
        }
        offset += AUDIT_BLOCK_STRIDE;
    }
    buf[offset..offset + tail.len()].copy_from_slice(&tail);

    if sha256::digest(buf) != GEN3_PAYLOAD_SHA256 {
        return Err(PayloadError::DigestMismatch);
    }
    Ok(())
}

pub fn poison(v: u32) -> bool {
    (v & 0xffff_0000) == 0xbadf_0000
}

pub fn bad(v: u32) -> bool {
    v == u32::MAX || poison(v)
}

pub fn gate_open(v: u32) -> bool {
    !poison(v) && (v & 0x10) != 0
}

pub fn gate_closed(v: u32) -> bool {
    v != u32::MAX && !poison(v) && (v & 0x10) == 0
}

pub fn bar_ready(boot0: u32) -> bool {
    !bad(boot0) && ((boot0 >> 20) & 0x1ff) == 0x166
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct GateSnapshot {
    pub before: [u32; GATE_COUNT],
    pub restore: [u32; GATE_COUNT],
}

impl GateSnapshot {
    pub fn capture(mut read: impl FnMut(u32) -> u32) -> Self {
        let mut before = [0u32; GATE_COUNT];
        let mut restore = [0u32; GATE_COUNT];
        for (index, gate) in GATES.iter().enumerate() {
            let v = read(gate.addr);
            before[index] = v;
            restore[index] = if gate_closed(v) {
                v
            } else {
                gate.canonical_closed
            };
        }
        Self { before, restore }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum GateRestoreStatus {
    Unchanged,
    Restored,
    RestoredPartial,
    Failed,
    Unexpected,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct GateReport {
    pub before: u32,
    pub post: u32,
    pub restore: u32,
    pub after: u32,
    pub status: GateRestoreStatus,
}

pub trait MmioIo {
    fn read32(&mut self, offset: u32) -> u32;
    fn write32(&mut self, offset: u32, value: u32);
}

struct Gen2Mmio<'a, T>(&'a mut T);

impl<T: Gen2Io> MmioIo for Gen2Mmio<'_, T> {
    fn read32(&mut self, offset: u32) -> u32 {
        self.0.mmio_read(offset)
    }
    fn write32(&mut self, offset: u32, value: u32) {
        self.0.mmio_write(offset, value);
    }
}

pub fn restore_gates(
    io: &mut impl MmioIo,
    snapshot: &GateSnapshot,
) -> ([GateReport; GATE_COUNT], bool) {
    let mut reports = [GateReport {
        before: 0,
        post: 0,
        restore: 0,
        after: 0,
        status: GateRestoreStatus::Unchanged,
    }; GATE_COUNT];
    let mut all_ok = true;
    for (index, gate) in GATES.iter().enumerate() {
        let before = snapshot.before[index];
        let restore = snapshot.restore[index];
        let got = io.read32(gate.addr);
        if got == before || got == restore {
            reports[index] = GateReport {
                before,
                post: got,
                restore,
                after: got,
                status: GateRestoreStatus::Unchanged,
            };
            continue;
        }
        if gate_open(got) {
            io.write32(gate.addr, restore);
            let after = io.read32(gate.addr);
            let status = if after == restore || (poison(before) && poison(after)) {
                GateRestoreStatus::Restored
            } else if gate_closed(after) {
                GateRestoreStatus::RestoredPartial
            } else {
                all_ok = false;
                GateRestoreStatus::Failed
            };
            reports[index] = GateReport {
                before,
                post: got,
                restore,
                after,
                status,
            };
            continue;
        }
        all_ok = false;
        reports[index] = GateReport {
            before,
            post: got,
            restore,
            after: got,
            status: GateRestoreStatus::Unexpected,
        };
    }
    (reports, all_ok)
}

/// Best-effort error-path closure if Booter failed after opening PLM gates.
pub fn recover_gates(
    io: &mut impl MmioIo,
    snapshot: &GateSnapshot,
) -> Option<[GateReport; GATE_COUNT]> {
    if !bar_ready(io.read32(0)) {
        return None;
    }
    let (reports, _) = restore_gates(io, snapshot);
    Some(reports)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Error {
    Preflight,
    WdataNonZero,
    SenseFailed,
    SenseTimeout,
    ShadowVerify,
    PolicyUnreadable,
    GateRestore,
    CapabilityNotPersistent,
    NativeState,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct DisplayStep {
    pub val: u32,
    pub val2: u32,
    pub stat_disp: u32,
    pub stat_head: u32,
    pub pdisp_cls: u32,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct DisplaySnapshot {
    pub fs_plm: u32,
    pub opt_plm: u32,
    pub en_sw: u32,
    pub priv2intfc: u32,
    pub fs_wr_sec: u32,
    pub defective: u32,
    pub dis_cp: u32,
    pub dis: u32,
    pub head_dis: u32,
    pub hdmi_dis: u32,
    pub ctrl_disp: u32,
    pub ctrl_head: u32,
    pub stat_disp: u32,
    pub stat_head: u32,
    pub pmc: u32,
    pub pdisp_cls: u32,
    pub pdisp_ip: u32,
    pub pdisp_cap: u32,
    pub pdisp_capb: u32,
    pub sor0_cap: u32,
    pub ttu_en: u32,
    pub devid_ovr_dis: u32,
    pub devida: u32,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct AuxPortProbe {
    pub stat_pre: u32,
    pub stat_post_hpd: u32,
    pub cfg_pre: u32,
    pub padctl_pre: u32,
    pub spare_pre: u32,
    pub dpcd_probed: bool,
    pub auxctl_post: u32,
    pub auxstat_post: u32,
    pub dpcd_w0: u32,
    pub dpcd_w1: u32,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct DisplayProbeReport {
    pub ran: bool,
    pub pre: DisplaySnapshot,
    pub s1_defective: DisplayStep,
    pub s2_dis_cp: DisplayStep,
    pub s3_dis: DisplayStep,
    pub s4_ctrl: DisplayStep,
    pub post_pmc: DisplaySnapshot,
    pub clk_init_ran: bool,
    pub gpio_sense_mask: u32,
    pub gpio_hpd_raw: [u32; 4],
    pub gpio_in_cntl: [u32; 7],
    pub gpio_in_cntl_post: [u32; 7],
    pub claim_6254e8: u32,
    pub sw_sys_cap: u32,
    pub clk_e8d0: u32,
    pub uphy_ctl: u32,
    pub uphy_sec_data: u32,
    pub uphy_fuse_pre: u32,
    pub uphy_fuse_post: u32,
    pub uphy_plm: u32,
    pub uphy_param: u32,
    pub uphy_cfg_ctrl: u32,
    pub uphy_cfg_status: u32,
    pub disppll_sec_fuse: u32,
    pub tmds_cal_fuse: u32,
    pub mst_clone_fuse: u32,
    pub e1b8_pre: u32,
    pub e1b8_post: u32,
    pub e288_pre: u32,
    pub e288_post: u32,
    pub trim_132a00_pre: u32,
    pub trim_132a00_post: u32,
    pub chn_610630: u32,
    pub evt_611860_pre: u32,
    pub evt_611860_post: u32,
    pub e5c4_plm: u32,
    pub e5c8_pre: u32,
    pub e5c8_post: u32,
    pub sci_fbc_pre: u32,
    pub sci_fbc_post: u32,
    pub e2e0_pre: u32,
    pub e2e0_post: u32,
    pub e2e4_pre: u32,
    pub e2e4_post: u32,
    pub sci_hpd_pre: u32,
    pub sci_hpd_post: u32,
    pub aux3_ctl_cold: u32,
    pub sor_caps: [u32; 4],
    pub fuses_extra: [u32; 6],
    pub aux: [AuxPortProbe; PMGR_DP_AUX_COUNT],
    pub post_gates: DisplaySnapshot,
    pub wdata_end: u32,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Report {
    pub result: Result<(), Error>,
    pub shadows_restored: u32,
    pub en_sw: u32,
    pub disable_gen3: u32,
    pub boot_gen23_dis: u32,
    pub boot_gen3_dis: u32,
    pub sm_ttu_en: u32,
    pub sm_speed_select_or: u32,
    pub tpc_unlocked: u32,
    pub active_sms: u32,
    pub devid_swapped: bool,
    pub active_devid: u32,
    pub priv_sec_en: u32,
    pub gsp_dbg_dis: u32,
    pub sec2_scp: u32,
    pub gsp_scp: u32,
    pub wdata: u32,
    pub lcap: u32,
    pub lcap2: u32,
    pub vsec: u32,
    pub xp0: u32,
    pub gpu_tls_set: bool,
    pub port_tls_set: bool,
    pub gates: [GateReport; GATE_COUNT],
    pub display: DisplayProbeReport,
}

fn capture_display(io: &mut impl Gen2ReadIo) -> DisplaySnapshot {
    DisplaySnapshot {
        fs_plm: io.mmio_read(FUSE_FLOORSWEEP_PLM),
        opt_plm: io.mmio_read(FUSE_OPT_PLM),
        en_sw: io.mmio_read(FUSE_EN_SW_OVERRIDE),
        priv2intfc: io.mmio_read(FUSE_PRIV2INTFC),
        fs_wr_sec: io.mmio_read(FUSE_OPT_SEC_FS_WR_SECURE),
        defective: io.mmio_read(FUSE_OPT_DISPLAY_DEFECTIVE),
        dis_cp: io.mmio_read(FUSE_OPT_DISPLAY_DISABLE_CP),
        dis: io.mmio_read(FUSE_OPT_DISPLAY_DISABLE),
        head_dis: io.mmio_read(FUSE_OPT_DISP_HEAD_DISABLE),
        hdmi_dis: io.mmio_read(FUSE_OPT_HDMI_DISABLE),
        ctrl_disp: io.mmio_read(FUSE_CTRL_OPT_DISPLAY),
        ctrl_head: io.mmio_read(FUSE_CTRL_OPT_DISP_HEAD),
        stat_disp: io.mmio_read(FUSE_STATUS_OPT_DISPLAY),
        stat_head: io.mmio_read(FUSE_STATUS_OPT_DISP_HEAD),
        pmc: io.mmio_read(PMC_ENABLE),
        pdisp_cls: io.mmio_read(PDISP_FE_CLASSES),
        pdisp_ip: io.mmio_read(PDISP_FE_IP_VER),
        pdisp_cap: io.mmio_read(PDISP_FE_HW_SYS_CAP),
        pdisp_capb: io.mmio_read(PDISP_FE_HW_SYS_CAPB),
        sor0_cap: io.mmio_read(PDISP_SOR0_CAP),
        ttu_en: io.mmio_read(FUSE_OPT_SM_TTU_EN),
        devid_ovr_dis: io.mmio_read(FUSE_OPT_DEVID_SW_OVR_DIS),
        devida: io.mmio_read(FUSE_OPT_PCIE_DEVIDA),
    }
}

fn run_display_probe(io: &mut impl Gen2Io, out: &mut DisplayProbeReport) {
    out.ran = true;
    out.pre = capture_display(io);

    // Step 1: Clear OPT_DISPLAY_DEFECTIVE (0x215d8)
    io.mmio_write(FUSE_OPT_DISPLAY_DEFECTIVE, 0);
    io.delay_us(100);
    out.s1_defective = DisplayStep {
        val: io.mmio_read(FUSE_OPT_DISPLAY_DEFECTIVE),
        val2: 0,
        stat_disp: io.mmio_read(FUSE_STATUS_OPT_DISPLAY),
        stat_head: io.mmio_read(FUSE_STATUS_OPT_DISP_HEAD),
        pdisp_cls: io.mmio_read(PDISP_FE_CLASSES),
    };

    // Step 2: Clear OPT_DISPLAY_DISABLE_CP (0x2124c)
    io.mmio_write(FUSE_OPT_DISPLAY_DISABLE_CP, 0);
    io.delay_us(100);
    out.s2_dis_cp = DisplayStep {
        val: io.mmio_read(FUSE_OPT_DISPLAY_DISABLE_CP),
        val2: 0,
        stat_disp: io.mmio_read(FUSE_STATUS_OPT_DISPLAY),
        stat_head: io.mmio_read(FUSE_STATUS_OPT_DISP_HEAD),
        pdisp_cls: io.mmio_read(PDISP_FE_CLASSES),
    };

    // Step 3: Clear OPT_DISPLAY_DISABLE (0x2137c) under FLOORSWEEP_PLM=0xFFFFFFFF + DSOV=0 + EN_SW=1
    io.mmio_write(FUSE_OPT_DISPLAY_DISABLE, 0);
    io.delay_us(100);
    out.s3_dis = DisplayStep {
        val: io.mmio_read(FUSE_OPT_DISPLAY_DISABLE),
        val2: 0,
        stat_disp: io.mmio_read(FUSE_STATUS_OPT_DISPLAY),
        stat_head: io.mmio_read(FUSE_STATUS_OPT_DISP_HEAD),
        pdisp_cls: io.mmio_read(PDISP_FE_CLASSES),
    };

    // Step 4: Clear CTRL_OPT_DISPLAY (0x21804) & CTRL_OPT_DISP_HEAD (0x21808)
    io.mmio_write(FUSE_CTRL_OPT_DISPLAY, 0);
    io.mmio_write(FUSE_CTRL_OPT_DISP_HEAD, 0);
    io.delay_us(100);
    out.s4_ctrl = DisplayStep {
        val: io.mmio_read(FUSE_CTRL_OPT_DISPLAY),
        val2: io.mmio_read(FUSE_CTRL_OPT_DISP_HEAD),
        stat_disp: io.mmio_read(FUSE_STATUS_OPT_DISPLAY),
        stat_head: io.mmio_read(FUSE_STATUS_OPT_DISP_HEAD),
        pdisp_cls: io.mmio_read(PDISP_FE_CLASSES),
    };

    // Step 4B (V12/V19): Clear opt_secure_uphy_cfg_wr_secure (0x211a4=0) AND test last remaining
    // untested volatile fuse shadows (spare_bit_10/14/18, opt_hda_dp_multi_stream_disable, opt_tmds_cal_valid)
    // BEFORE pulsing PMC_ENABLE.PDISP (0->1) so PDISP/PMGR sees them from reset! (Restored cleanly before OS handoff.)
    out.uphy_fuse_pre = io.mmio_read(FUSE_OPT_SEC_UPHY_WR_SECURE);
    out.disppll_sec_fuse = io.mmio_read(FUSE_OPT_SEC_DISPPLL_WR_SECURE);
    out.tmds_cal_fuse = io.mmio_read(FUSE_OPT_TMDS_CAL_VALID);
    out.mst_clone_fuse = io.mmio_read(FUSE_OPT_DISP_MST_CLONE);
    if !bad(out.uphy_fuse_pre) && out.uphy_fuse_pre != 0 {
        io.mmio_write(FUSE_OPT_SEC_UPHY_WR_SECURE, 0);
        io.delay_us(100);
    }
    out.uphy_fuse_post = io.mmio_read(FUSE_OPT_SEC_UPHY_WR_SECURE);

    // Step 4C (V21): Strictly ONLY proven-safe Boots 18-22 DEVINIT writes under unlocked PLMs!
    // (0xE1B8, 0xE288, 0x132A00 are READ-ONLY — V20 proved writing them stalls the PRI ring -> badf1020!)
    out.aux3_ctl_cold = io.mmio_read(PMGR_DP_AUXCTL_BASE + 3 * PMGR_DP_AUX_STRIDE);
    out.e5c4_plm = io.mmio_read(0x0000_e5c4);
    out.e5c8_pre = io.mmio_read(0x0000_e5c8);
    out.sci_fbc_pre = io.mmio_read(0x0011_8fbc);
    out.e2e0_pre = io.mmio_read(0x0000_e2e0);
    out.e2e4_pre = io.mmio_read(0x0000_e2e4);
    out.sci_hpd_pre = io.mmio_read(0x0011_8e0c);
    out.e1b8_pre = io.mmio_read(0x0000_e1b8);
    out.e288_pre = io.mmio_read(0x0000_e288);
    out.trim_132a00_pre = io.mmio_read(0x0013_2a00);

    io.mmio_write(0x0000_e5c8, 0x0000_0001);
    io.mmio_write(0x0000_e2e0, 0xffff_ffff);
    io.mmio_write(0x0000_e2e4, 0xffff_ffff);
    io.mmio_write(0x0011_8fbc, 0x0000_0000);
    io.delay_us(500);
    out.e5c8_post = io.mmio_read(0x0000_e5c8);
    out.sci_fbc_post = io.mmio_read(0x0011_8fbc);
    out.e2e0_post = io.mmio_read(0x0000_e2e0);
    out.e2e4_post = io.mmio_read(0x0000_e2e4);
    out.sci_hpd_post = io.mmio_read(0x0011_8e0c);
    out.e1b8_post = io.mmio_read(0x0000_e1b8);
    out.e288_post = io.mmio_read(0x0000_e288);
    out.trim_132a00_post = io.mmio_read(0x0013_2a00);

    // Step 5: Pulse NV_PMC_ENABLE.PDISP (bit 30) 0 -> 1 to release/reset PDISP engine
    let pmc0 = io.mmio_read(PMC_ENABLE);
    if !bad(pmc0) {
        io.mmio_write(PMC_ENABLE, pmc0 & !PMC_ENABLE_PDISP);
        io.delay_us(1000);
        io.mmio_write(PMC_ENABLE, pmc0 | PMC_ENABLE_PDISP);
        io.delay_us(2000);
    }
    out.post_pmc = capture_display(io);

    // Step 5B (V12): Replay EXACT Asus RTX 2070 (0x745f..0x76b0) DispPLL + SW_SYS_CAP + SOR/UPHY init
    // (Uses RTX 2070 values: 0x87100004/0x87100000/0xE9A0=0x20000000/0xEAC4=0x87100001/0xEB98=0x608 + RTX_UPHY_CFG_SEQ)
    if !bad(out.post_pmc.pdisp_cls) && out.post_pmc.pdisp_cls != 0 {
        out.clk_init_ran = true;
        io.mmio_write(0x0013_7270, 0x8710_0004);
        let r = io.mmio_read(0x0013_7180);
        io.mmio_write(0x0013_7180, (r & 0xdfff_fefc) | 0x2000_0003);
        for off in [0x0000_e9c0, 0x0000_e9c4, 0x0000_e9c8, 0x0000_e9cc] {
            io.mmio_write(off, 0x8710_0000);
        }
        for off in [0x0000_e900, 0x0000_e904, 0x0000_e908, 0x0000_e90c] {
            io.mmio_write(off, 0x2000_0000);
        }
        io.mmio_write(0x0000_ebc4, 0x8710_0000);
        for off in [0x0000_e940, 0x0000_e944, 0x0000_e948, 0x0000_e94c] {
            io.mmio_write(off, 0x2000_0000);
        }
        io.mmio_write(0x0000_e9a0, 0x2000_0000);
        io.mmio_write(0x0000_eac4, 0x8710_0001);
        io.mmio_write(0x0000_eac0, 0x2000_0000);
        let r = io.mmio_read(0x0000_eb80);
        io.mmio_write(0x0000_eb80, r & 0xffff_fffc);
        io.delay_us(5);
        io.mmio_write(0x0000_eb90, 0xf000_0000);
        let r = io.mmio_read(0x0000_eb8c);
        io.mmio_write(0x0000_eb8c, (r & 0xffff_f4ff) | 0x0000_0900);
        io.mmio_write(0x0000_eb84, 0x0001_2801);
        io.mmio_write(0x0000_eb98, 0x0000_0608);
        let r = io.mmio_read(0x0000_eb80);
        io.mmio_write(0x0000_eb80, (r & 0xffff_ffee) | 0x0000_0011);
        io.delay_us(64);
        let r = io.mmio_read(0x0000_eb80);
        io.mmio_write(0x0000_eb80, r & 0xffff_fff7);
        let r = io.mmio_read(0x0000_e8c0);
        io.mmio_write(0x0000_e8c0, (r & 0xffff_ffef) | 0x0000_0010);
        for _ in 0..500u32 {
            let st = io.mmio_read(0x0000_e8d0);
            out.clk_e8d0 = st;
            if (st & 0x10) == 0x10 {
                break;
            }
            io.delay_us(100);
        }

        // Full rtx2070_gop.efi (0x192e4..0x19486) SW_SYS_CAP + SOR/HEAD/WIN cap mirrors + VGA claim release (0x6254e8)
        for &(src, dst) in &[
            (0x0061_0060u32, 0x0064_0000u32),
            (0x0061_0064, 0x0064_0004),
            (0x0061_0068, 0x0064_0008),
            (0x0061_0070, 0x0064_000c),
        ] {
            let v = io.mmio_read(src);
            if !bad(v) {
                io.mmio_write(dst, v);
            }
        }
        for i in 0..4u32 {
            let v = io.mmio_read(0x0061_c000 + i * 0x800);
            if !bad(v) { io.mmio_write(0x0064_0144 + i * 8, v); }
            let h0 = io.mmio_read(0x0061_6140 + i * 0x800);
            if !bad(h0) { io.mmio_write(0x0064_0680 + i * 0x20, h0); }
            let h1 = io.mmio_read(0x0061_614c + i * 0x800);
            if !bad(h1) { io.mmio_write(0x0064_068c + i * 0x20, h1); }
        }
        for i in 0..8u32 {
            let w = io.mmio_read(0x0063_0104 + i * 0x800);
            if !bad(w) { io.mmio_write(0x0064_0784 + i * 0x20, w); }
        }
        let clm = io.mmio_read(0x0062_54e8);
        if !bad(clm) && (clm & 1) != 0 {
            io.mmio_write(0x0062_54e8, clm & !1u32);
            for _ in 0..500u32 {
                if (io.mmio_read(0x0062_54e8) & 2) == 0 { break; }
                io.delay_us(10);
            }
        }
        // Read-only capture of NV_PDISP_FE_CHNSTATUS_CORE (0x610630) & EVT_STAT_CTRL_DISP (0x611860)
        out.chn_610630 = io.mmio_read(0x0061_0630);
        out.evt_611860_pre = io.mmio_read(0x0061_1860);
        out.evt_611860_post = out.evt_611860_pre;
        out.sw_sys_cap = io.mmio_read(PDISP_FE_SW_SYS_CAP);

        out.uphy_plm = io.mmio_read(PDISP_CMGR_UPHY_SEC_PLM);
        let r = io.mmio_read(PDISP_CMGR_UPHY_CTL);
        if !bad(r) {
            io.mmio_write(PDISP_CMGR_UPHY_CTL, (r & 0xffff_ff80) | 0x7f);
        }
        io.mmio_write(0x0061_c080, 0);
        io.mmio_write(0x0061_c084, 0);
        io.mmio_write(0x0061_c880, 0);
        io.mmio_write(0x0061_c884, 0);
        let r = io.mmio_read(PDISP_CMGR_UPHY_SEC_DATA);
        if !bad(r) {
            io.mmio_write(PDISP_CMGR_UPHY_SEC_DATA, (r & 0x1fff_ffff) | 0x2000_0000);
            for &val in &RTX_UPHY_CFG_SEQ {
                io.mmio_write(PDISP_CMGR_UPHY_SEC_DATA, val);
            }
            let r2 = io.mmio_read(PDISP_CMGR_UPHY_SEC_DATA);
            io.mmio_write(PDISP_CMGR_UPHY_SEC_DATA, (r2 & 0x1fff_ffff) | 0x4000_0000);
        }
        out.uphy_ctl = io.mmio_read(PDISP_CMGR_UPHY_CTL);
        out.uphy_sec_data = io.mmio_read(PDISP_CMGR_UPHY_SEC_DATA);
        out.uphy_param = io.mmio_read(PDISP_CMGR_UPHY_SEC_PARAM);
        out.uphy_cfg_ctrl = io.mmio_read(PDISP_CMGR_UPHY_CFG_CTRL);
        out.uphy_cfg_status = io.mmio_read(PDISP_CMGR_UPHY_CFG_STATUS);
    }

    // Restore 0x211a4 shadow back to stock value cleanly after UPHY init
    if !bad(out.uphy_fuse_pre) && out.uphy_fuse_pre != 0 {
        io.mmio_write(FUSE_OPT_SEC_UPHY_WR_SECURE, out.uphy_fuse_pre);
        io.delay_us(100);
    }

    // Step 5C (V10): Read GPIO + GPIO_INPUT_CNTL_1..7, route ASUS RTX2070 HPD_2/3/4 (in3=GPIO27, in4=GPIO17, in5=GPIO18, INV=1),
    // and probe ALL 7 AUX0..6 ports with exact nvlddmkm Turing DPAUX protocol (SEMA_REQ + RESET 1->0 + 400us + TRANSACTREQ + release).
    let mut gmask = 0u32;
    for line in 0..32u32 {
        let v = io.mmio_read(0x0000_d610 + line * 4);
        if !bad(v) && ((v >> 14) & 1) != 0 {
            gmask |= 1u32 << line;
        }
    }
    out.gpio_sense_mask = gmask;
    out.gpio_hpd_raw = [
        io.mmio_read(0x0000_d610 + 14 * 4),
        io.mmio_read(0x0000_d610 + 17 * 4),
        io.mmio_read(0x0000_d610 + 18 * 4),
        io.mmio_read(0x0000_d610 + 27 * 4),
    ];
    for idx in 0..7usize {
        out.gpio_in_cntl[idx] = io.mmio_read(0x0000_d740 + (idx as u32) * 4);
    }
    for i in 0..PMGR_DP_AUX_COUNT {
        let stride = (i as u32) * PMGR_DP_AUX_STRIDE;
        out.aux[i].stat_pre = io.mmio_read(PMGR_DP_AUXSTAT_BASE + stride);
    }

    // Program NV_PMGR_GPIO_INPUT_CNTL_3/4/5 (0xD748/0xD74C/0xD750) to match Asus RTX 2070 DCB GPIO v4.1:
    // bit 8 = INV_YES (0x100, active-low HPD), bits 7:0 = PINNUM (27=0x1b, 17=0x11, 18=0x12).
    io.mmio_write(0x0000_d748, 0x0000_011b); // in3 -> AUX2 (IFP_C, GPIO[27], INV=1)
    io.mmio_write(0x0000_d74c, 0x0000_0111); // in4 -> AUX3 (IFP_D, GPIO[17], INV=1)
    io.mmio_write(0x0000_d750, 0x0000_0112); // in5 -> AUX4 (IFP_E, GPIO[18], INV=1)
    io.delay_us(2000);
    for idx in 0..7usize {
        out.gpio_in_cntl_post[idx] = io.mmio_read(0x0000_d740 + (idx as u32) * 4);
    }

    out.claim_6254e8 = io.mmio_read(0x0062_54e8);
    out.sor_caps = [
        io.mmio_read(PDISP_SOR0_CAP),
        io.mmio_read(PDISP_SOR1_CAP),
        io.mmio_read(PDISP_SOR2_CAP),
        io.mmio_read(PDISP_SOR3_CAP),
    ];
    out.fuses_extra = [
        io.mmio_read(0x0002_12fc),
        io.mmio_read(0x0002_163c),
        io.mmio_read(0x0002_16f4),
        io.mmio_read(0x0002_13f4),
        io.mmio_read(0x0002_167c),
        io.mmio_read(0x0002_12a4),
    ];
    for i in 0..PMGR_DP_AUX_COUNT {
        let stride = (i as u32) * PMGR_DP_AUX_STRIDE;
        let stat_addr = PMGR_DP_AUXSTAT_BASE + stride;
        let hpd_irq_addr = PMGR_HPD_IRQ_CONFIG_BASE + stride;
        let pad_addr = PMGR_HYBRID_PADCTL_BASE + stride;
        let spare_addr = PMGR_HYBRID_SPARE_BASE + stride;
        let ctl_addr = PMGR_DP_AUXCTL_BASE + stride;
        let addr_reg = PMGR_DP_AUXADDR_BASE + stride;

        let stat_hpd = io.mmio_read(stat_addr);
        let cfg = io.mmio_read(hpd_irq_addr);
        let pad = io.mmio_read(pad_addr);
        let spare = io.mmio_read(spare_addr);
        out.aux[i].stat_post_hpd = stat_hpd;
        out.aux[i].cfg_pre = cfg;
        out.aux[i].padctl_pre = pad;
        out.aux[i].spare_pre = spare;

        if !bad(stat_hpd) && !bad(pad) && !bad(spare) {
            out.aux[i].dpcd_probed = true;
            // Exact Turing PMGR AUX init (dev_pmgr.ref.txt + nouveau auxgm200.c + nvlddmkm 0x1417b9b41):
            // 1) Power up hybrid pad (PAD_PWR=0), set MODE=AUX(0), AUX_INPUT_RCV=1, I2C_SCL/SDA_INPUT_RCV=0.
            io.mmio_write(spare_addr, spare & !1u32);
            io.mmio_write(pad_addr, (pad & !0x0000_c001u32) | 2u32);
            // 2) CRITICAL V13 FIX: Clear NV_PMGR_HPD_IRQ_CONFIG_AUTO_DPCD_READ (bit 16 = 0) before manual AUX!
            if !bad(cfg) {
                io.mmio_write(hpd_irq_addr, (cfg & !0x0001_ffffu32) | 0x0000_00fa);
            }
            // 3) Wait for NV_PMGR_DP_AUXSTAT_AUXCTL_STATE (bits 23:20) == IDLE (0)
            for _ in 0..200u32 {
                let s = io.mmio_read(stat_addr);
                if bad(s) || (s & 0x00f0_0000) == 0 {
                    break;
                }
                io.delay_us(100);
            }
            io.delay_us(500);

            // 4) Acquire AUXCTL semaphore (SEMA_REQUEST=1 << 20, SEMA_GRANT=1 << 24):
            let ctl0 = io.mmio_read(ctl_addr);
            if !bad(ctl0) {
                io.mmio_write(ctl_addr, (ctl0 & !0x0070_0000) | 0x0010_0000);
                for _ in 0..20u32 {
                    let g = (io.mmio_read(ctl_addr) >> 24) & 7;
                    if g == 1 {
                        break;
                    }
                    io.delay_us(50);
                }
            }

            // 5) DPCD 0x0000..0x0003 read (CMD=9 AUXRD, LEN=3 => 4 bytes, preserving non-cmd/len bits like rtx2070_gop.efi):
            let ctl_cur = io.mmio_read(ctl_addr);
            let base_ctl: u32 = ((ctl_cur & !0x0071_f1ff) | 0x0010_0000) | (9u32 << 12) | 3u32;
            for _attempt in 0..3u32 {
                io.mmio_write(stat_addr, 0x0000_0f00);
                io.mmio_write(addr_reg, 0x0000_0000);
                io.mmio_write(ctl_addr, base_ctl | 0x8000_0000);
                io.mmio_write(ctl_addr, base_ctl);
                io.delay_us(400);
                io.mmio_write(ctl_addr, base_ctl | 0x0001_0000);
                for _ in 0..400u32 {
                    let c = io.mmio_read(ctl_addr);
                    out.aux[i].auxctl_post = c;
                    if bad(c) || (c & 0x0001_0000) == 0 {
                        break;
                    }
                    io.delay_us(100);
                }
                let st = io.mmio_read(stat_addr);
                out.aux[i].auxstat_post = st;
                out.aux[i].dpcd_w0 = io.mmio_read(PMGR_DP_AUXDATA_READ_W0_BASE + stride);
                if !bad(st) && (st & 0x0000_0f00) == 0 {
                    io.mmio_write(stat_addr, 0x0000_0f00);
                    io.mmio_write(addr_reg, 0x0000_0004);
                    io.mmio_write(ctl_addr, base_ctl | 0x8000_0000);
                    io.mmio_write(ctl_addr, base_ctl);
                    io.delay_us(400);
                    io.mmio_write(ctl_addr, base_ctl | 0x0001_0000);
                    for _ in 0..400u32 {
                        let c = io.mmio_read(ctl_addr);
                        if bad(c) || (c & 0x0001_0000) == 0 {
                            break;
                        }
                        io.delay_us(100);
                    }
                    out.aux[i].dpcd_w1 = io.mmio_read(PMGR_DP_AUXDATA_READ_W0_BASE + stride);
                    break;
                }
                io.delay_us(1000);
            }

            // Release AUXCTL semaphore (SEMA_REQUEST=0) cleanly:
            let ctl_end = io.mmio_read(ctl_addr);
            if !bad(ctl_end) {
                io.mmio_write(ctl_addr, ctl_end & !0x0070_0000);
            }
        }
    }
}

fn fuse_sense_ctrl(io: &mut impl Gen2Io) -> Result<(), Error> {
    if io.mmio_read(FUSE_WDATA) != 0 {
        return Err(Error::WdataNonZero);
    }
    io.mmio_write(FUSE_CTRL, FUSE_CTRL_CMD_SENSE_CTRL);
    for i in 0..5000u32 {
        let c = io.mmio_read(FUSE_CTRL);
        if bad(c) {
            io.mmio_write(FUSE_CTRL, 0);
            return Err(Error::SenseFailed);
        }
        if i > 5 && (c & FUSE_CTRL_STATE_MASK) == FUSE_CTRL_STATE_IDLE {
            io.mmio_write(FUSE_CTRL, 0);
            return if io.mmio_read(FUSE_WDATA) == 0 {
                Ok(())
            } else {
                Err(Error::WdataNonZero)
            };
        }
        io.delay_us(10);
    }
    io.mmio_write(FUSE_CTRL, 0);
    Err(Error::SenseTimeout)
}

fn pcie_cap_offset(io: &mut impl Gen2ReadIo, device: Device) -> Option<u8> {
    let cap_ptr = io.config_read(device, 0x34);
    if cap_ptr == u32::MAX {
        return None;
    }
    let mut offset = (cap_ptr & 0xff) as u8;
    let mut seen = 0u64;
    for _ in 0..48 {
        if offset == 0 {
            break;
        }
        if !(0x40..=0xfc).contains(&offset) || offset & 3 != 0 {
            return None;
        }
        let bit = 1u64 << (offset / 4);
        if seen & bit != 0 {
            return None;
        }
        seen |= bit;
        let header = io.config_read(device, offset);
        if header == u32::MAX {
            return None;
        }
        if (header & 0xff) == 0x10 {
            if offset > 0xcc || ((header >> 16) & 0xf) < 2 {
                return None;
            }
            return Some(offset);
        }
        offset = ((header >> 8) & 0xff) as u8;
    }
    None
}

fn seed_tls_gen3(io: &mut impl Gen2Io, device: Device, cap: u8, require_port_gen3: bool) -> bool {
    if require_port_gen3 {
        let lcap = io.config_read(device, cap + 0x0c);
        let lcap2 = io.config_read(device, cap + 0x2c);
        if lcap == u32::MAX || lcap2 == u32::MAX || (lcap & 0xf) < 3 || (lcap2 & 0x8) == 0 {
            return false;
        }
    }
    let ctl2_dw = io.config_read(device, cap + 0x30);
    if ctl2_dw == u32::MAX {
        return false;
    }
    let old = ctl2_dw as u16;
    if old & 0x410 != 0 {
        return false;
    }
    let wanted = (old & !0xf) | 3;
    if (old & 0xf) == 3 {
        return true;
    }
    io.config_write16(device, cap + 0x30, wanted)
}

fn check_native_full(io: &mut impl Gen2ReadIo) -> Result<(), Error> {
    if !bar_ready(io.mmio_read(0)) {
        return Err(Error::NativeState);
    }
    let snapshot = Snapshot {
        ss0: io.mmio_read(reg::SS0),
        ss1: io.mmio_read(reg::SS1),
        wpr2_hi: io.mmio_read(reg::WPR_HI),
        wpr2_lo: io.mmio_read(reg::WPR_LO),
        sec2_cpu: io.mmio_read(reg::SEC2 + reg::CPU),
        mailbox0: io.mmio_read(reg::SEC2 + reg::MBOX0),
        feat_plm: io.mmio_read(reg::FEAT_PLM),
    };
    snapshot
        .check_booter_completion(Control::Full)
        .map_err(|_| Error::NativeState)?;
    let gsp = io.mmio_read(reg::GSP + reg::CPU);
    if bad(gsp) || (gsp & 0x10) == 0 {
        return Err(Error::NativeState);
    }
    Ok(())
}

/// Execute the volatile software PCIe Gen3 unlock after native FULL compute
/// completion with the 7-gate payload. Always closes all seven PLM gates.
pub fn run(
    io: &mut impl Gen2Io,
    snapshot: &GateSnapshot,
    shadows: &mut [u32; FUSE_SHADOW_COUNT],
    devid_swap: bool,
) -> Report {
    run_with_hook(io, snapshot, shadows, devid_swap, |_| {})
}

/// Run the Gen3 fuse-shadow/XVE policy and optionally perform work (for example
/// ReBAR relocation) after the policy is applied but before the PLM gates are
/// closed.  The XVE/BAR configuration window is only reliable while these gates
/// are open; closing them before ReBAR is what made the post-Gen3 ReBAR attempt
/// fail on real hardware.
pub fn run_with_hook<T, F>(
    io: &mut T,
    snapshot: &GateSnapshot,
    shadows: &mut [u32; FUSE_SHADOW_COUNT],
    devid_swap: bool,
    hook: F,
) -> Report
where
    T: Gen2Io,
    F: FnOnce(&mut T),
{
    let mut report = Report {
        result: Ok(()),
        shadows_restored: 0,
        en_sw: 0,
        disable_gen3: 0,
        boot_gen23_dis: 0,
        boot_gen3_dis: 0,
        sm_ttu_en: 0,
        sm_speed_select_or: 0,
        tpc_unlocked: 0,
        active_sms: 0,
        devid_swapped: false,
        active_devid: 0,
        priv_sec_en: 0,
        gsp_dbg_dis: 0,
        sec2_scp: 0,
        gsp_scp: 0,
        wdata: 0,
        lcap: 0,
        lcap2: 0,
        vsec: 0,
        xp0: 0,
        gpu_tls_set: false,
        port_tls_set: false,
        gates: [GateReport {
            before: 0,
            post: 0,
            restore: 0,
            after: 0,
            status: GateRestoreStatus::Unchanged,
        }; GATE_COUNT],
        display: DisplayProbeReport::default(),
    };

    let work_result = execute_body(io, shadows, devid_swap, &mut report);
    if work_result.is_ok() {
        hook(io);
    }

    let (gates, gates_ok) = restore_gates(&mut Gen2Mmio(io), snapshot);
    report.gates = gates;
    if report.display.ran {
        report.display.post_gates = capture_display(io);
        report.display.wdata_end = io.mmio_read(FUSE_WDATA);
    }

    if let Err(err) = work_result {
        report.result = Err(err);
        return report;
    }
    if !gates_ok {
        report.result = Err(Error::GateRestore);
        return report;
    }

    report.lcap = io.mmio_read(XVE_LINK_CAP);
    report.lcap2 = io.mmio_read(XVE_LINK_CAP2);
    report.vsec = io.mmio_read(XVE_VSEC_DEVICE);
    report.xp0 = io.mmio_read(XP3G_STATUS0);
    if bad(report.lcap) || bad(report.lcap2) || (report.lcap & 0xf) < 3 || (report.lcap2 & 0x8) == 0
    {
        report.result = Err(Error::CapabilityNotPersistent);
        return report;
    }
    if let Err(err) = check_native_full(io) {
        report.result = Err(err);
        return report;
    }
    report.result = Ok(());
    report
}

fn execute_body(
    io: &mut impl Gen2Io,
    shadows: &mut [u32; FUSE_SHADOW_COUNT],
    devid_swap: bool,
    report: &mut Report,
) -> Result<(), Error> {
    let ctrl = io.mmio_read(FUSE_CTRL);
    let orig_dbg = io.mmio_read(FUSE_DEBUGCTRL);
    let wdata = io.mmio_read(FUSE_WDATA);
    report.wdata = wdata;

    if !bar_ready(io.mmio_read(0))
        || GATES.iter().any(|g| !gate_open(io.mmio_read(g.addr)))
        || poison(ctrl)
        || (ctrl & FUSE_CTRL_STATE_MASK) != FUSE_CTRL_STATE_IDLE
        || (ctrl & FUSE_CTRL_CMD_MASK) != 0
        || poison(orig_dbg)
    {
        return Err(Error::Preflight);
    }
    if wdata != 0 {
        return Err(Error::WdataNonZero);
    }

    for (index, slot) in shadows.iter_mut().enumerate() {
        *slot = io.mmio_read(FUSE_SHADOW_START + (index as u32) * 4);
    }

    io.mmio_write(FUSE_DEBUGCTRL, orig_dbg | FUSE_DEBUGCTRL_SENSE_ZERO);
    let sense_res = fuse_sense_ctrl(io);
    io.mmio_write(FUSE_DEBUGCTRL, orig_dbg);
    sense_res?;

    io.mmio_write(FUSE_EN_SW_OVERRIDE, 1);
    let mut restored = 0u32;
    for (index, &pre) in shadows.iter().enumerate() {
        let off = FUSE_SHADOW_START + (index as u32) * 4;
        if off == FUSE_OPT_DISABLE_GEN3_SPEED
            || off == FUSE_OPT_PCIE_BOOT_GEN23_DIS
            || off == FUSE_OPT_PCIE_BOOT_GEN3_DIS
            || off == FUSE_OPT_SM_TTU_EN
            || off == FUSE_OPT_TPC_GPC0_DISABLE
            || off == FUSE_OPT_TPC_GPC1_DISABLE
            || off == FUSE_OPT_TPC_GPC2_DISABLE
            || (devid_swap
                && (off == FUSE_OPT_DEVID_SW_OVR_DIS
                    || off == FUSE_OPT_PCIE_DEVIDA
                    || off == FUSE_OPT_PCIE_DEVIDB))
            || (off >= FUSE_OPT_SM_SPEED_SELECT_START
                && off
                    < FUSE_OPT_SM_SPEED_SELECT_START + (FUSE_OPT_SM_SPEED_SELECT_COUNT as u32) * 4)
        {
            continue;
        }
        if poison(pre) || pre == u32::MAX {
            continue;
        }
        if io.mmio_read(off) != pre {
            io.mmio_write(off, pre);
            if io.mmio_read(off) == pre {
                restored += 1;
            }
        }
    }
    io.mmio_write(FUSE_OPT_DISABLE_GEN3_SPEED, 0);
    io.mmio_write(FUSE_OPT_PCIE_BOOT_GEN23_DIS, 0);
    io.mmio_write(FUSE_OPT_PCIE_BOOT_GEN3_DIS, 0);
    io.mmio_write(FUSE_OPT_SM_TTU_EN, 1);
    for index in 0..FUSE_OPT_SM_SPEED_SELECT_COUNT as u32 {
        io.mmio_write(FUSE_OPT_SM_SPEED_SELECT_START + index * 4, 0);
    }

    // Unlock only non-defective, non-CP-disabled TPCs across GPC0..2.
    let tpc_regs: [(u32, u32, u32, u32, u32); TU106_GPC_COUNT] = [
        (
            FUSE_OPT_TPC_GPC0_DISABLE,
            FUSE_OPT_TPC_GPC0_DEFECTIVE,
            FUSE_OPT_TPC_GPC0_DISABLE_CP,
            FUSE_CTRL_OPT_TPC_GPC0,
            FUSE_STATUS_OPT_TPC_GPC0,
        ),
        (
            FUSE_OPT_TPC_GPC1_DISABLE,
            FUSE_OPT_TPC_GPC1_DEFECTIVE,
            FUSE_OPT_TPC_GPC1_DISABLE_CP,
            FUSE_CTRL_OPT_TPC_GPC0 + 4,
            FUSE_STATUS_OPT_TPC_GPC0 + 4,
        ),
        (
            FUSE_OPT_TPC_GPC2_DISABLE,
            FUSE_OPT_TPC_GPC2_DEFECTIVE,
            FUSE_OPT_TPC_GPC2_DISABLE_CP,
            FUSE_CTRL_OPT_TPC_GPC0 + 8,
            FUSE_STATUS_OPT_TPC_GPC0 + 8,
        ),
    ];
    let mut tpc_unlocked = 0u32;
    for &(opt_dis, defective, dis_cp, ctrl_off, _) in &tpc_regs {
        let dis = io.mmio_read(opt_dis);
        let def = io.mmio_read(defective);
        let cp = io.mmio_read(dis_cp);
        if bad(dis) || bad(def) || bad(cp) {
            continue;
        }
        let safe = dis & (def | cp);
        if safe != dis {
            io.mmio_write(opt_dis, safe);
            io.mmio_write(ctrl_off, 0);
            tpc_unlocked += ((dis & !safe) & TU106_TPC_MASK).count_ones();
        }
    }
    io.delay_us(100);

    let mut active_tpcs = 0u32;
    for &(_, _, _, _, status_off) in &tpc_regs {
        let st = io.mmio_read(status_off);
        if !bad(st) {
            active_tpcs += TU106_TPC_PER_GPC - (st & TU106_TPC_MASK).count_ones();
        }
    }
    report.tpc_unlocked = tpc_unlocked;
    report.active_sms = active_tpcs * 2;

    let mut target_devida = 0u32;
    let mut target_devidb = 0u32;
    if devid_swap {
        target_devida = if report.active_sms >= 36 {
            TU106_DEVIDA_RTX2070
        } else {
            TU106_DEVIDA_RTX2060S
        };
        target_devidb = target_devida + 0x40;
        io.mmio_write(FUSE_OPT_DEVID_SW_OVR_DIS, 0);
        io.mmio_write(FUSE_OPT_PCIE_DEVIDA, target_devida);
        io.mmio_write(FUSE_OPT_PCIE_DEVIDB, target_devidb);
        io.delay_us(50);
    }
    let xve_id = io.mmio_read(XVE_ID);
    if !bad(xve_id) {
        report.active_devid = xve_id >> 16;
    }
    report.devid_swapped = devid_swap;

    report.shadows_restored = restored;
    report.en_sw = io.mmio_read(FUSE_EN_SW_OVERRIDE);
    report.disable_gen3 = io.mmio_read(FUSE_OPT_DISABLE_GEN3_SPEED);
    report.boot_gen23_dis = io.mmio_read(FUSE_OPT_PCIE_BOOT_GEN23_DIS);
    report.boot_gen3_dis = io.mmio_read(FUSE_OPT_PCIE_BOOT_GEN3_DIS);
    report.sm_ttu_en = io.mmio_read(FUSE_OPT_SM_TTU_EN);
    let mut ss_or = 0u32;
    for index in 0..FUSE_OPT_SM_SPEED_SELECT_COUNT as u32 {
        ss_or |= io.mmio_read(FUSE_OPT_SM_SPEED_SELECT_START + index * 4);
    }
    report.sm_speed_select_or = ss_or;
    report.priv_sec_en = io.mmio_read(FUSE_OPT_PRIV_SEC_EN);
    report.gsp_dbg_dis = io.mmio_read(FUSE_OPT_GSP_DEBUG_DIS);
    report.sec2_scp = io.mmio_read(SEC2_SCP_CTL_STAT);
    report.gsp_scp = io.mmio_read(GSP_SCP_CTL_STAT);
    report.wdata = io.mmio_read(FUSE_WDATA);

    if report.wdata != 0 {
        return Err(Error::WdataNonZero);
    }
    if report.en_sw != 1
        || report.disable_gen3 != 0
        || report.boot_gen23_dis != 0
        || report.boot_gen3_dis != 0
        || report.sm_ttu_en != 1
        || report.sm_speed_select_or != 0
        || report.priv_sec_en != 1
        || report.gsp_dbg_dis != 1
        || bad(report.sec2_scp)
        || bad(report.gsp_scp)
        || (report.sec2_scp & SCP_CTL_STAT_DEBUG_MODE) != 0
        || (report.gsp_scp & SCP_CTL_STAT_DEBUG_MODE) != 0
        || (devid_swap
            && (io.mmio_read(FUSE_OPT_DEVID_SW_OVR_DIS) != 0
                || io.mmio_read(FUSE_OPT_PCIE_DEVIDA) != target_devida
                || io.mmio_read(FUSE_OPT_PCIE_DEVIDB) != target_devidb
                || xve_id != ((target_devida << 16) | 0x10de)))
    {
        return Err(Error::ShadowVerify);
    }

    run_display_probe(io, &mut report.display);

    let hier = io.mmio_read(XVE_VSEC_HIERARCHY);
    let cya = io.mmio_read(XP_PL_CYA0);
    let cfg = io.mmio_read(XP_LINK_CFG0);
    let pl = io.mmio_read(XP_PL_LINK_RATE);
    if bad(hier) || bad(cya) || bad(cfg) || bad(pl) {
        return Err(Error::PolicyUnreadable);
    }
    io.mmio_write(XVE_VSEC_HIERARCHY, (hier & !(1 << 12)) | 1);
    io.mmio_write(XVE_PRIV_MISC1, 0x60b4_ad00);
    io.mmio_write(XP3G_VAL0, 0x0000_0000);
    io.mmio_write(XP3G_OVR0, 0x0000_0001);
    io.mmio_write(XP_PL_CYA0, cya & !((1 << 2) | (1 << 3)));
    io.mmio_write(XP_LINK_CFG0, (cfg & !0x000c_0000) | 0x000c_0000);
    io.mmio_write(XP_PL_LINK_RATE, (pl & !0x0006_0000) | 0x0006_0000);
    io.delay_us(200);

    if let Some(gpu_cap) = pcie_cap_offset(io, Device::Gpu) {
        report.gpu_tls_set = seed_tls_gen3(io, Device::Gpu, gpu_cap, false);
    }
    if let Ok(port) = gen2::discover(io) {
        let port_dev = Device::Port(port.bridge);
        if let Some(port_cap) = pcie_cap_offset(io, port_dev) {
            report.port_tls_set = seed_tls_gen3(io, port_dev, port_cap, true);
        }
    }
    Ok(())
}

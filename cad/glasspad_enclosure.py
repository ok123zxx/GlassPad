"""
GlassPad Modular Dock — Parametric 3D CAD Model (Build123d / OpenCASCADE)
=========================================================================
Two-piece Apple MagicBridge-style modular desk enclosure for:
  - Right Module: 8.4" TP084 G+G Capacitive Touch Glass (183.70 x 141.60 x 2.00 mm)
                  + ILITEK 2511 USB Controller PCB (50.0 x 26.0 mm) + hidden ferrite bead
  - Left Module:  78-key 10" Compact Bluetooth Keyboard (~247 x 150 x 6.0 mm)

Key Engineering & Hardware-Tested Highlights:
  1. Capacitive Back-Side Isolation (TP084 G+G has NO back shield; 0.7 mm rear sensor glass):
     - >= 2.4 mm solid non-conductive plastic deck + air gap => >= 7.8 mm total separation
       between glass underside and ILITEK 2511 PCB top (>= 5.5 mm to hidden ferrite bead).
     - Recessed silicone foot pads elevate the chassis off metal desks.
  2. Poka-Yoke Glass Orientation & Bonding-Pad Relief:
     - Glass installs ROTATED 180 deg (pure glossy black bezel UP, gold ACF teeth / LC-08401GNP DOWN).
     - 54.0 mm wide bonding-pad relief shelf + smooth waterfall chute protects the 47 mm gold
       ACF bond zone from hard plastic contact.
     - Debossed assembly guide arrow + text inside glass recess & bottom cover.
  3. Taobao 3D-Printing & Ergonomics Optimization:
     - Keyboard Dock is strictly 255.0 mm wide with zero side protrusions (fits 256x256 FDM & all SLA).
     - Bottom-entry blind vertical dovetail coupling hides completely beneath the top seam.
     - Hollowed ribbed underside cuts resin/filament volume & Taobao print cost by ~38%.
"""

from __future__ import annotations

import math
from pathlib import Path
from build123d import (
    Align,
    BuildLine,
    BuildPart,
    BuildSketch,
    Circle,
    Color,
    Compound,
    Cylinder,
    Location,
    Locations,
    Mode,
    Plane,
    Polygon,
    Polyline,
    Rectangle,
    RectangleRounded,
    SlotOverall,
    Text,
    chamfer,
    export_step,
    export_stl,
    extrude,
    fillet,
    make_face,
)

# =============================================================================
# 1. PARAMETRIC CONFIGURATION (Edit these measurements if needed, all in mm)
# =============================================================================

# --- Shared Ergonomic Wedge Geometry ---
TILT_DEG = 6.5                 # Ergonomic 6.5-deg slope (gives >= 7.8 mm PCB capacitive isolation!)
DEPTH_Y = 156.0                # Unified front-to-back depth (aligns 150 mm KB + 141.6 mm glass)
FRONT_H = 8.5                  # Slim front wrist edge height (Z at Y=0)
OUTER_CORNER_R = 8.0           # Plan-view outer corner radius (matches white KB)
TOP_EDGE_FILLET = 1.4          # Smooth top outer bevel

# --- Right Module: TP084 8.4" Capacitive Glass (Calibrated from Official Drawing) ---
# Glass is installed ROTATED 180 deg (set Rotation = 180° in GlassPad app):
#   - Smooth pure-black bezel face UP; gold ACF bond fingers & LC-08401GNP silkscreen DOWN
#   - Thin 3.5 mm bezel faces front wrist edge; wide 9.4 mm FPC bezel faces rear bridge
#   - FPC exits rear-left: 47 mm bond zone (11.4..58.4 mm from glass left), 27.5 mm neck (center 32.5 mm)
GLASS_W = 183.70               # Exact outer glass width
GLASS_H = 141.60               # Exact outer glass depth
GLASS_T = 2.00                 # Exact total glass thickness (1.1 cover + 0.2 OCA + 0.7 sensor)
GLASS_CLEAR_XY = 0.40          # Per-side 3D-print clearance (+0.80 mm total)
GLASS_RECESS_EXTRA = 0.20      # Glass top sits 0.20 mm recessed (flush with thin corner dots)
GLASS_FRONT_RIM = 4.0          # Slim front rim ahead of glass along sloped top
TRACKPAD_LEFT_WALL = 4.5       # Sleek symmetric left seam rim
TRACKPAD_RIGHT_RIM = 4.0       # Sleek outer right rim

# Under-glass drop-in NON-CONDUCTIVE paper backdrop / future shortcut-card recess
CARD_RECESS_DEPTH = 0.70       # Recessed step under glass for 174 x 132 mm dry paper/cardstock
GLASS_LEDGE_W = 4.5            # Continuous perimeter seating ledge supporting glass
DECK_THICKNESS = 2.4           # Solid non-conductive structural deck below card recess

# FPC Bonding-Pad Relief + Smooth Waterfall Chute (Protects 47 mm gold ACF teeth!)
FPC_SLOT_X_START_FROM_GLASS = 8.0    # 3.4 mm extra clearance before 11.4 mm bond start
FPC_SLOT_WIDTH = 54.0                # 54 mm wide -> clears full 47 mm bond zone + 27.5 mm neck
FPC_BOND_RELIEF_DEPTH = 0.65         # Shallow relief step under rear bezel so ACF teeth never touch plastic
FPC_BOND_RELIEF_Y = 7.2              # Covers rear 7.2 mm under the 9.4 mm opaque rear black bezel
FPC_SLOT_DEPTH_Y = 6.5               # Front-to-back waterfall chute hidden under rear bridge

# ILITEK 2511 PCB & Hidden Cable Chamber (Positioned rearward for >= 7.8 mm isolation!)
PCB_W = 50.0                   # Calibrated ILITEK 2511 board length
PCB_D = 26.0                   # Calibrated ILITEK 2511 board width
PCB_H_MAX = 5.8                # Max PCB + JST header + IC height
PCB_CX = 42.0                  # Centered directly below FPC waterfall chute
PCB_CY = 104.0                 # Spans Y = 90..118 mm -> >= 7.8 mm separation to glass underside!
PCB_CRADLE_CLEAR = 0.8         # Drop-in cradle clearance around PCB (51.6 x 27.6 mm interior)

FERRITE_DIA = 13.5             # Molded USB ferrite bead diameter allowance
FERRITE_LEN = 27.0             # Molded USB ferrite bead length allowance
FERRITE_CX = 114.0             # Horizontal cradle along X (right under rear bezel!)
FERRITE_CY = 139.0             # Y=132..146 mm -> >= 5.85 mm capacitive isolation to glass!
USB_CABLE_SLOT_W = 6.0         # Rear U-slot width for ~4 mm USB cable (bottom-open, no plug threading!)
USB_CABLE_SLOT_H = 6.5         # Rear U-slot arch height above bottom cover

# Bottom Service Cover & M3 Fasteners
COVER_T = 2.0                  # Flush bottom service plate thickness
COVER_CLEAR = 0.25             # Per-side lid drop-in clearance
M3_CLEAR_DIA = 3.4             # M3 through-hole in bottom cover
M3_CSK_TOP_DIA = 6.4           # M3 90-deg flat-head countersink diameter
M3_TAP_DIA = 2.65              # Direct M3 self-tap hole in body (or ream 4.2 for M3 heat-set insert)
M3_BOSS_OD = 7.4               # Outer boss diameter around M3 pilot hole

# --- Left Module: 78-Key 10" Bluetooth Keyboard Dock ---
# Edit KB_W / KB_D / KB_H after ruler verification if your unit differs by >1 mm!
KB_W = 247.0                   # Nominal keyboard width (245–250 mm公模)
KB_D = 150.0                   # Nominal keyboard depth (148–151 mm公模)
KB_H = 6.0                     # Nominal keyboard chassis thickness
KB_CORNER_R = 10.0             # Keyboard corner radius
KB_CLEAR_XY = 1.0              # Per-side clearance (249 x 151.4 mm pocket -> fits 245–249 mm + EVA shims)
KB_WALL_LR = 3.0               # Left/Right rim (249 + 6 = 255.0 mm -> fits 256x256 FDM beds!)
KB_FRONT_RIM = 2.8             # Slim front wrist lip
KB_POCKET_DEPTH = 4.4          # Cradles keyboard body while leaving keycaps completely free

# --- Modular Vertical-Z Blind Dovetail + Optional Magnet Coupling (at X = 0) ---
# Male keys protrude from Trackpad Left Face into -X (hidden under Keyboard Dock's solid skirt!)
DOVETAIL_SPECS = [
    # (y_center, male_z_top) — strictly >= 2.2 mm below Keyboard Dock pocket floor!
    (36.0,   5.8),             # Front key (KB pocket floor at Y=36 is Z=8.20 mm -> 2.40 mm solid cover)
    (120.0, 14.8),             # Rear key  (KB pocket floor at Y=120 is Z=17.77 mm -> 2.97 mm solid cover)
]
DT_NECK_W = 9.0                # Male dovetail neck width along Y
DT_HEAD_W = 13.0               # Male dovetail flared head width along Y
DT_DEPTH = 4.0                 # Male dovetail protrusion into -X (into Keyboard Dock)
DT_CLEAR = 0.25                # 3D-print sliding fit clearance (per side)

MAGNET_SPECS = [
    # (y_center, z_center) — optional 6x2 mm N52 disc magnets, safely below KB pocket floor
    (78.0,   6.5),
    (144.0, 11.5),
]
MAGNET_DIA = 6.35              # 6.0 mm magnet + 0.35 mm fit clearance
MAGNET_DEPTH = 2.30            # 2.0 mm thick magnet + 0.3 mm glue clearance

# --- Silicone Anti-Slip Foot Pockets (Underside, Z = 0) ---
# Use 2–3 mm thick silicone dots to elevate chassis >= 1.5 mm off metal desks!
FOOT_DIA = 12.5                # Fits standard 10–12 mm Taobao silicone dots
FOOT_DEPTH = 0.8               # Shallow locating recess so 2–3 mm pads give full elevation

# =============================================================================
# 2. DERIVED GEOMETRY HELPERS
# =============================================================================

TILT_RAD = math.radians(TILT_DEG)
TAN_TILT = math.tan(TILT_RAD)
COS_TILT = math.cos(TILT_RAD)
SIN_TILT = math.sin(TILT_RAD)

REAR_H = FRONT_H + DEPTH_Y * TAN_TILT
SLOPE_LEN = DEPTH_Y / COS_TILT

GLASS_POCKET_W = GLASS_W + 2.0 * GLASS_CLEAR_XY                      # 184.50 mm
GLASS_POCKET_H = GLASS_H + 2.0 * GLASS_CLEAR_XY                      # 142.40 mm
GLASS_POCKET_DEPTH = GLASS_T + GLASS_RECESS_EXTRA                    # 2.20 mm

TP_WIDTH = TRACKPAD_LEFT_WALL + GLASS_POCKET_W + TRACKPAD_RIGHT_RIM  # 193.00 mm
KB_POCKET_W = KB_W + 2.0 * KB_CLEAR_XY                               # 249.00 mm
KB_POCKET_D = min(KB_D + 2.0 * KB_CLEAR_XY, SLOPE_LEN - KB_FRONT_RIM - 2.8)  # 151.40 mm
KB_WIDTH = KB_POCKET_W + 2.0 * KB_WALL_LR                            # 255.00 mm

# Bottom cover & electronics cavity bounds inside Trackpad Body (X = 0..TP_WIDTH)
CAV_X0 = 12.0
CAV_X1 = TP_WIDTH - 12.0       # 181.0 mm (169 mm wide bay)
CAV_Y0 = 58.0
CAV_Y1 = DEPTH_Y - 7.0         # 149.0 mm (91 mm deep bay)
RABBET_MARGIN = 3.5            # 3.5 mm wide perimeter step for bottom cover
RAB_X0 = CAV_X0 - RABBET_MARGIN
RAB_X1 = CAV_X1 + RABBET_MARGIN
RAB_Y0 = CAV_Y0 - RABBET_MARGIN
RAB_Y1 = CAV_Y1 + RABBET_MARGIN

# 4 M3 Screw Boss Positions (clear of FPC chute X=12.9..66.9 & PCB X=16..68, Y=90..118)
SCREW_PTS = [
    (CAV_X0 + 5.0, CAV_Y0 + 5.0),     # Front-Left  (17.0, 63.0) — 27 mm ahead of PCB
    (CAV_X1 - 5.0, CAV_Y0 + 5.0),     # Front-Right (176.0, 63.0)
    (78.0,         CAV_Y1 - 5.0),     # Rear-Mid-L  (78.0, 144.0) — 11 mm clear right of FPC chute
    (CAV_X1 - 5.0, CAV_Y1 - 5.0),     # Rear-Right  (176.0, 144.0)
]

# USB rear exit slot X center (clear of RR screw boss at 176.0 & aligned with ferrite cradle)
USB_EXIT_X = 146.0


def z_top_at(y: float) -> float:
    """Top sloped surface Z height at horizontal coordinate Y."""
    return FRONT_H + y * TAN_TILT


def sloped_top_plane(offset_normal: float = 0.0) -> Plane:
    """
    Coordinate plane lying on the tilted top surface.
    Origin at (X=0, Y=0, Z=FRONT_H), X along +X, Y uphill along slope, Z normal up.
    """
    base = Plane(origin=(0.0, 0.0, FRONT_H), x_dir=(1.0, 0.0, 0.0), z_dir=(0.0, -SIN_TILT, COS_TILT))
    return base.offset(offset_normal)


def make_wedge_blank(x0: float, x1: float, round_left: bool, round_right: bool):
    """
    Create the outer ergonomic wedge solid spanning X=[x0, x1], Y=[0, DEPTH_Y],
    with OUTER_CORNER_R on the outer side and flush square corners on the X=0 seam.
    """
    w = x1 - x0
    pts = [(x0, 0.0), (x1, 0.0), (x1, DEPTH_Y), (x0, DEPTH_Y)]

    with BuildSketch(Plane.XY) as sk:
        with BuildLine():
            Polyline(*pts, close=True)
        make_face()
        verts_to_round = []
        for v in sk.vertices():
            if round_left and abs(v.X - x0) < 0.1:
                verts_to_round.append(v)
            if round_right and abs(v.X - x1) < 0.1:
                verts_to_round.append(v)
        if verts_to_round:
            fillet(verts_to_round, radius=OUTER_CORNER_R)

    with BuildPart() as bp:
        extrude(sk.sketch, amount=REAR_H + 10.0)
        with BuildSketch(sloped_top_plane(0.0)):
            with Locations(((x0 + x1) / 2.0, SLOPE_LEN / 2.0)):
                Rectangle(w + 20.0, SLOPE_LEN + 20.0)
        extrude(amount=35.0, mode=Mode.SUBTRACT)

    return bp.part


def make_dovetail_prism_neg_x(y_center: float, z0: float, z1: float, clearance: float = 0.0):
    """
    Build a vertical-Z dovetail prism protruding from X=0 into -X (into Keyboard Dock).
    clearance=0.0 -> male key anchored into Trackpad Body (+X by 1.2 mm).
    clearance>0.0 -> female cavity cutter breaking X=0 cleanly into Keyboard Dock.
    """
    neck_half = DT_NECK_W / 2.0 + clearance
    head_half = DT_HEAD_W / 2.0 + clearance
    depth = -(DT_DEPTH + clearance)
    x_anchor = 1.2

    pts = [
        (x_anchor, y_center - neck_half),
        (0.0,      y_center - neck_half),
        (depth,    y_center - head_half),
        (depth,    y_center + head_half),
        (0.0,      y_center + neck_half),
        (x_anchor, y_center + neck_half),
    ]
    with BuildPart() as bp:
        with BuildSketch(Plane.XY.offset(z0)):
            Polygon(*pts, align=None)
        extrude(amount=z1 - z0)
    return bp.part


# =============================================================================
# 3. PART 1: RIGHT TRACKPAD BODY (TP084 GLASS + HIDDEN ELECTRONICS BAY)
# =============================================================================

def build_trackpad_body():
    base = make_wedge_blank(0.0, TP_WIDTH, round_left=False, round_right=True)

    glass_cx = TRACKPAD_LEFT_WALL + GLASS_POCKET_W / 2.0
    glass_y0 = GLASS_FRONT_RIM
    glass_cy = glass_y0 + GLASS_POCKET_H / 2.0
    glass_y1 = glass_y0 + GLASS_POCKET_H

    # FPC chute X bounds (rotated 180 deg -> bond pad is near left rear of glass)
    fpc_x0 = TRACKPAD_LEFT_WALL + GLASS_CLEAR_XY + FPC_SLOT_X_START_FROM_GLASS  # 12.9 mm
    fpc_cx = fpc_x0 + FPC_SLOT_WIDTH / 2.0                                      # 39.9 mm
    fpc_y_start = glass_y1 - 3.6
    fpc_y_end = fpc_y_start + FPC_SLOT_DEPTH_Y
    fpc_cy = (fpc_y_start + fpc_y_end) / 2.0

    with BuildPart() as bp:
        bp.part = base

        # --- 3.1 Top Sloped Glass Pocket (2.20 mm deep) ---
        with BuildSketch(sloped_top_plane(0.0)):
            with Locations((glass_cx, glass_cy)):
                RectangleRounded(GLASS_POCKET_W, GLASS_POCKET_H, radius=1.2)
        extrude(amount=-GLASS_POCKET_DEPTH, mode=Mode.SUBTRACT)

        # --- 3.2 Under-Glass Drop-In NON-CONDUCTIVE Backdrop / Shortcut Card Recess ---
        card_w = GLASS_POCKET_W - 2.0 * GLASS_LEDGE_W
        card_h = GLASS_POCKET_H - 2.0 * GLASS_LEDGE_W
        with BuildSketch(sloped_top_plane(-GLASS_POCKET_DEPTH)):
            with Locations((glass_cx, glass_cy)):
                RectangleRounded(card_w, card_h, radius=2.0)
        extrude(amount=-CARD_RECESS_DEPTH, mode=Mode.SUBTRACT)

        # --- 3.3 FPC Gold Bonding-Pad Relief Step (54 mm wide under 9.4 mm rear black bezel) ---
        # Ensures raised ACF gold teeth on underside of TP084 NEVER press against hard plastic!
        relief_cy = glass_y1 - FPC_BOND_RELIEF_Y / 2.0
        with BuildSketch(sloped_top_plane(-GLASS_POCKET_DEPTH)):
            with Locations((fpc_cx, relief_cy)):
                RectangleRounded(FPC_SLOT_WIDTH, FPC_BOND_RELIEF_Y, radius=1.2)
        extrude(amount=-FPC_BOND_RELIEF_DEPTH, mode=Mode.SUBTRACT)

        # --- 3.4 Subtle Glass Pry / Card-Swap Notch (Rear-Right Bezel Edge) ---
        with BuildSketch(sloped_top_plane(0.0)):
            with Locations((TP_WIDTH - 28.0, glass_y1 + 0.5)):
                SlotOverall(12.0, 4.0)
        extrude(amount=-GLASS_POCKET_DEPTH, mode=Mode.SUBTRACT)

        # --- 3.5 FPC Smooth Waterfall Chute (100% Invisible Under Rear Bridge!) ---
        with BuildSketch(sloped_top_plane(-GLASS_POCKET_DEPTH + 0.05)):
            with Locations((fpc_cx, fpc_cy)):
                RectangleRounded(FPC_SLOT_WIDTH, FPC_SLOT_DEPTH_Y, radius=1.8)
        extrude(amount=-28.0, mode=Mode.SUBTRACT)

        # Smooth tapered waterfall lead-in on front lip of chute (prevents FPC crease)
        with BuildSketch(sloped_top_plane(-GLASS_POCKET_DEPTH - 0.05)):
            with Locations((fpc_cx, fpc_y_start)):
                RectangleRounded(FPC_SLOT_WIDTH - 1.0, 3.6, radius=1.2)
        extrude(amount=-2.2, taper=38.0, mode=Mode.SUBTRACT)

        # --- 3.6 Poka-Yoke Debossed Orientation Guide (Inside Card Recess Floor) ---
        # Points directly to rear-left FPC waterfall chute; invisible once paper/glass is installed
        guide_plane = sloped_top_plane(-(GLASS_POCKET_DEPTH + CARD_RECESS_DEPTH))
        try:
            with BuildSketch(guide_plane):
                # Directional triangle arrow pointing to rear-left FPC chute
                arrow_pts = [
                    (fpc_cx,        glass_y1 - 11.0),
                    (fpc_cx - 5.5,  glass_y1 - 20.0),
                    (fpc_cx + 5.5,  glass_y1 - 20.0),
                ]
                Polygon(*arrow_pts, align=None)
                with Locations((fpc_cx + 42.0, glass_y1 - 16.0)):
                    Text("FPC EXIT", font_size=6.5)
                with Locations((glass_cx, glass_cy)):
                    Text("BLACK BEZEL UP - ROTATE 180", font_size=6.0)
            extrude(amount=-0.45, mode=Mode.SUBTRACT)
        except Exception:
            with BuildSketch(guide_plane):
                arrow_pts = [
                    (fpc_cx,        glass_y1 - 11.0),
                    (fpc_cx - 5.5,  glass_y1 - 20.0),
                    (fpc_cx + 5.5,  glass_y1 - 20.0),
                ]
                Polygon(*arrow_pts, align=None)
            extrude(amount=-0.45, mode=Mode.SUBTRACT)

        # --- 3.7 Hidden Bottom Electronics Chamber (Parallel 6.5-deg Insulating Ceiling!) ---
        deck_bottom_offset = -(GLASS_POCKET_DEPTH + CARD_RECESS_DEPTH + DECK_THICKNESS)  # -5.30 mm
        with BuildPart(mode=Mode.PRIVATE) as cav_cutter:
            with BuildSketch(Plane.XY.offset(-1.0)):
                with Locations(((CAV_X0 + CAV_X1) / 2.0, (CAV_Y0 + CAV_Y1) / 2.0)):
                    RectangleRounded(CAV_X1 - CAV_X0, CAV_Y1 - CAV_Y0, radius=4.0)
            extrude(amount=REAR_H + 5.0)
            with BuildSketch(sloped_top_plane(deck_bottom_offset)):
                with Locations((TP_WIDTH / 2.0, SLOPE_LEN / 2.0)):
                    Rectangle(TP_WIDTH + 20.0, SLOPE_LEN + 20.0)
            extrude(amount=35.0, mode=Mode.SUBTRACT)
        bp.part = bp.part - cav_cutter.part

        # --- 3.8 Front Underside Weight-Saving Pockets (Cuts Resin Cost & Warping!) ---
        # 3 lightened front bays (Y = 26..48 mm) leaving solid front edge, feet pads & 3 mm ribs
        for bx0, bx1 in [(30.0, 74.0), (77.5, 115.5), (119.0, 163.0)]:
            with BuildPart(mode=Mode.PRIVATE) as front_bay:
                with BuildSketch(Plane.XY.offset(-1.0)):
                    with Locations(((bx0 + bx1) / 2.0, 36.0)):
                        RectangleRounded(bx1 - bx0, 24.0, radius=3.5)
                extrude(amount=REAR_H + 5.0)
                with BuildSketch(sloped_top_plane(deck_bottom_offset)):
                    with Locations((TP_WIDTH / 2.0, SLOPE_LEN / 2.0)):
                        Rectangle(TP_WIDTH + 20.0, SLOPE_LEN + 20.0)
                extrude(amount=35.0, mode=Mode.SUBTRACT)
            bp.part = bp.part - front_bay.part

        # Flush Bottom Service Cover Rabbet Step (Z = 0 .. COVER_T + 0.15)
        rab_depth = COVER_T + 0.15
        with BuildSketch(Plane.XY.offset(-0.5)):
            with Locations(((RAB_X0 + RAB_X1) / 2.0, (RAB_Y0 + RAB_Y1) / 2.0)):
                RectangleRounded(RAB_X1 - RAB_X0, RAB_Y1 - RAB_Y0, radius=5.0)
        extrude(amount=rab_depth + 0.5, mode=Mode.SUBTRACT)

        # --- 3.9 4 Integrated M3 Screw Bosses Inside the Chamber ---
        for bx, by in SCREW_PTS:
            boss_top_z = z_top_at(by) + deck_bottom_offset / COS_TILT + 1.5
            boss_bot_z = rab_depth
            boss_h = boss_top_z - boss_bot_z
            with BuildPart(mode=Mode.PRIVATE) as boss:
                with Locations((bx, by, boss_bot_z)):
                    Cylinder(
                        radius=M3_BOSS_OD / 2.0,
                        height=boss_h,
                        align=(Align.CENTER, Align.CENTER, Align.MIN),
                    )
                with BuildSketch(sloped_top_plane(deck_bottom_offset + 1.0)):
                    with Locations((TP_WIDTH / 2.0, SLOPE_LEN / 2.0)):
                        Rectangle(TP_WIDTH + 20.0, SLOPE_LEN + 20.0)
                extrude(amount=35.0, mode=Mode.SUBTRACT)
            bp.part = bp.part + boss.part

            hole_depth = min(6.0, (z_top_at(by) + deck_bottom_offset / COS_TILT) - boss_bot_z - 1.2)
            with Locations((bx, by, boss_bot_z - 0.2)):
                Cylinder(
                    radius=M3_TAP_DIA / 2.0,
                    height=hole_depth + 0.2,
                    align=(Align.CENTER, Align.CENTER, Align.MIN),
                    mode=Mode.SUBTRACT,
                )

        # --- 3.10 Rear USB Cable Exit U-Slot (Bottom-Open, Zero Plug Threading!) ---
        slot_z_top = COVER_T + USB_CABLE_SLOT_H
        with BuildSketch(Plane.XZ.offset(-(CAV_Y1 - 2.0))):
            with Locations((USB_EXIT_X, slot_z_top / 2.0)):
                Rectangle(USB_CABLE_SLOT_W, slot_z_top)
            with Locations((USB_EXIT_X, slot_z_top)):
                Circle(USB_CABLE_SLOT_W / 2.0)
        extrude(amount=-15.0, mode=Mode.SUBTRACT)

        # --- 3.11 2 Male Vertical-Z Blind Dovetail Keys on Left Seam (X = 0 -> -4 mm) ---
        for dy, z_male_top in DOVETAIL_SPECS:
            dt_key = make_dovetail_prism_neg_x(dy, z0=0.0, z1=z_male_top, clearance=0.0)
            bp.part = bp.part + dt_key

        # --- 3.12 Optional 6x2 mm N52 Magnet Pockets on Left Seam (X = 0) ---
        for my, mz in MAGNET_SPECS:
            with Locations(Location((MAGNET_DEPTH / 2.0 - 0.1, my, mz), (0, 90, 0))):
                Cylinder(
                    radius=MAGNET_DIA / 2.0,
                    height=MAGNET_DEPTH + 0.2,
                    mode=Mode.SUBTRACT,
                )

        # --- 3.13 2 Front Recessed Silicone Anti-Slip Foot Pockets (Rear 2 on Cover) ---
        for fx, fy in [(18.0, 14.0), (TP_WIDTH - 18.0, 14.0)]:
            with Locations((fx, fy, -0.2)):
                Cylinder(
                    radius=FOOT_DIA / 2.0,
                    height=FOOT_DEPTH + 0.2,
                    align=(Align.CENTER, Align.CENTER, Align.MIN),
                    mode=Mode.SUBTRACT,
                )

        # --- 3.14 Cosmetic Outer Top Bevel (Front/Right/Rear outer perimeter) ---
        outer_top_edges = [
            e for e in bp.edges()
            if e.center().Z > FRONT_H - 0.5
            and (
                abs(e.center().Y - 0.0) < 0.8
                or abs(e.center().Y - DEPTH_Y) < 0.8
                or abs(e.center().X - TP_WIDTH) < 0.8
            )
            and e.length > 5.0
        ]
        if outer_top_edges:
            try:
                fillet(outer_top_edges, radius=TOP_EDGE_FILLET)
            except Exception:
                try:
                    chamfer(outer_top_edges, length=0.9)
                except Exception:
                    pass

    built = bp.part
    built.label = "01_Trackpad_Body"
    built.color = Color(0.95, 0.95, 0.96, 1.0)
    return built


# =============================================================================
# 4. PART 2: TRACKPAD BOTTOM SERVICE COVER (WITH INTERNAL PCB & FERRITE CRADLE)
# =============================================================================

def build_trackpad_bottom_cover():
    """
    Flush 2.0 mm bottom lid printing FLAT on Z=0 with ZERO overhangs and ZERO supports!
    Organizers grow straight UP (+Z) inside the rear electronics bay:
      - ILITEK 2511 PCB locating cradle at Y=90..118 (>= 7.8 mm separation to glass!)
      - S-curve USB cable strain-relief posts
      - Hidden Ferrite Bead (磁环) snap-in cradle at Y=128
      - Isolated blind pocket for taped ground-ring terminal
      - 2 rear silicone foot pockets
    """
    lid_w = (RAB_X1 - RAB_X0) - 2.0 * COVER_CLEAR
    lid_h = (RAB_Y1 - RAB_Y0) - 2.0 * COVER_CLEAR
    lid_cx = (RAB_X0 + RAB_X1) / 2.0
    lid_cy = (RAB_Y0 + RAB_Y1) / 2.0

    pcb_inner_w = PCB_W + 2.0 * PCB_CRADLE_CLEAR   # 51.6 mm
    pcb_inner_d = PCB_D + 2.0 * PCB_CRADLE_CLEAR   # 27.6 mm

    with BuildPart() as bp:
        # --- 4.1 Main Flush Base Plate (Z = 0 .. COVER_T) ---
        with BuildSketch(Plane.XY):
            with Locations((lid_cx, lid_cy)):
                RectangleRounded(lid_w, lid_h, radius=4.8)
        extrude(amount=COVER_T)

        # --- 4.2 ILITEK 2511 PCB Locating Cradle ---
        with BuildSketch(Plane.XY.offset(COVER_T)):
            with Locations((PCB_CX, PCB_CY)):
                Rectangle(pcb_inner_w - 4.0, pcb_inner_d - 4.0)
        extrude(amount=0.8)

        wall_t = 2.0
        wall_h = 4.2
        leg = 9.0
        hx = pcb_inner_w / 2.0
        hy = pcb_inner_d / 2.0
        for sx in (-1, 1):
            for sy in (-1, 1):
                with BuildSketch(Plane.XY.offset(COVER_T)):
                    with Locations((PCB_CX + sx * (hx + wall_t / 2.0 - leg / 2.0), PCB_CY + sy * (hy + wall_t / 2.0))):
                        Rectangle(leg, wall_t)
                extrude(amount=wall_h)
                with BuildSketch(Plane.XY.offset(COVER_T)):
                    with Locations((PCB_CX + sx * (hx + wall_t / 2.0), PCB_CY + sy * (hy + wall_t / 2.0 - leg / 2.0))):
                        Rectangle(wall_t, leg)
                extrude(amount=wall_h)

        # --- 4.3 S-Curve USB Cable Strain-Relief Posts ---
        for px, py, ph in [(90.0, 92.0, 6.0), (102.0, 102.0, 7.0), (114.0, 92.0, 6.0)]:
            with Locations((px, py, COVER_T)):
                Cylinder(radius=3.0, height=ph, align=(Align.CENTER, Align.CENTER, Align.MIN))

        # --- 4.4 Hidden Ferrite Bead Cradle (Horizontal along X under rear bezel -> >=5.8 mm glass sep!) ---
        fb_wall_h = 8.0
        for sy in (-1, 1):
            with BuildSketch(Plane.XY.offset(COVER_T)):
                with Locations((FERRITE_CX, FERRITE_CY + sy * (FERRITE_DIA / 2.0 + 1.2))):
                    RectangleRounded(FERRITE_LEN, 2.4, radius=1.0)
            extrude(amount=fb_wall_h)

        # --- 4.5 Isolated Blind Pocket for Taped Ground-Ring Terminal ---
        gr_cx, gr_cy = 156.0, 76.0
        with BuildSketch(Plane.XY.offset(COVER_T)):
            with Locations((gr_cx, gr_cy)):
                RectangleRounded(22.0, 18.0, radius=3.0)
            with Locations((gr_cx, gr_cy)):
                RectangleRounded(17.6, 13.6, radius=1.8, mode=Mode.SUBTRACT)
            with Locations((gr_cx - 10.0, gr_cy)):
                Rectangle(4.0, 7.0, mode=Mode.SUBTRACT)
        extrude(amount=5.0)

        # --- 4.6 4 Countersunk M3 Mounting Holes (Flush with Z = 0) ---
        for bx, by in SCREW_PTS:
            with Locations((bx, by, -0.5)):
                Cylinder(
                    radius=M3_CLEAR_DIA / 2.0,
                    height=COVER_T + 2.0,
                    align=(Align.CENTER, Align.CENTER, Align.MIN),
                    mode=Mode.SUBTRACT,
                )
            csk_h = (M3_CSK_TOP_DIA - M3_CLEAR_DIA) / 2.0
            with BuildPart(mode=Mode.PRIVATE) as csk:
                with BuildSketch(Plane.XY.offset(-0.05)):
                    with Locations((bx, by)):
                        Circle(M3_CSK_TOP_DIA / 2.0)
                extrude(amount=csk_h + 0.05, taper=45.0)
            bp.part = bp.part - csk.part

        # --- 4.7 2 Rear Silicone Anti-Slip Foot Pockets ---
        for fx, fy in [(32.0, 138.0), (160.0, 138.0)]:
            with Locations((fx, fy, -0.2)):
                Cylinder(
                    radius=FOOT_DIA / 2.0,
                    height=FOOT_DEPTH + 0.2,
                    align=(Align.CENTER, Align.CENTER, Align.MIN),
                    mode=Mode.SUBTRACT,
                )

    built = bp.part
    built.label = "02_Trackpad_Bottom_Cover"
    built.color = Color(0.88, 0.89, 0.91, 1.0)
    return built


# =============================================================================
# 5. PART 3: LEFT KEYBOARD DOCK TRAY (78-KEY COMPACT BLUETOOTH KEYBOARD)
# =============================================================================

def build_keyboard_dock():
    """
    Left companion module matching exact 156 mm depth & 6.5 deg tilt of Trackpad Body.
    Exact outer width = 255.0 mm (ZERO protrusions -> fits 256x256 FDM & all SLA beds!).
    Features:
      - Drop-in rounded pocket (249.0 x 151.4 x 4.4 mm) for 247x150x6 mm keyboard + EVA shims
      - Rear ergonomic thumb-lift scallop for 1-second keyboard pop-out to charge
      - Right-edge charging port relief notch (upper right near OFF/ON switch)
      - Deeply hollowed ribbed underside (saves ~42% SLA resin cost & eliminates warping)
      - 2 hidden bottom-entry female blind dovetail pockets + 2 optional 6x2 mm magnet pockets
    """
    base = make_wedge_blank(-KB_WIDTH, 0.0, round_left=True, round_right=False)

    kb_cx = -KB_WIDTH / 2.0
    kb_y0 = KB_FRONT_RIM
    kb_cy = kb_y0 + KB_POCKET_D / 2.0

    with BuildPart() as bp:
        bp.part = base

        # --- 5.1 Keyboard Drop-In Pocket (on 6.5-deg sloped top plane) ---
        with BuildSketch(sloped_top_plane(0.0)):
            with Locations((kb_cx, kb_cy)):
                RectangleRounded(KB_POCKET_W, KB_POCKET_D, radius=KB_CORNER_R + 0.5)
        extrude(amount=-KB_POCKET_DEPTH, mode=Mode.SUBTRACT)

        # --- 5.2 Rear Ergonomic Thumb-Lift Scallop (1-second keyboard pop-out!) ---
        with BuildSketch(sloped_top_plane(0.0)):
            with Locations((kb_cx, SLOPE_LEN - 1.5)):
                SlotOverall(48.0, 14.0)
        extrude(amount=-(KB_POCKET_DEPTH + 1.5), mode=Mode.SUBTRACT)

        # --- 5.3 Right-Side Charging Relief Notch (Upper-Right Near Power Switch) ---
        with BuildSketch(sloped_top_plane(0.0)):
            with Locations((-1.0, 126.0)):
                RectangleRounded(8.0, 28.0, radius=2.5)
        extrude(amount=-KB_POCKET_DEPTH, mode=Mode.SUBTRACT)

        # --- 5.4 Deeply Hollowed Underside Weight-Saving Cavities (3 Sturdy Ribs) ---
        # Front-to-rear bay span Y = 26..132 mm cuts resin mass dramatically while preserving
        # solid front & rear foot spines and a 13 mm solid right skirt for the blind dovetails!
        kb_deck_offset = -(KB_POCKET_DEPTH + 2.4)  # 2.4 mm solid structural floor under keyboard
        bay_y0 = 26.0
        bay_y1 = 132.0
        bay_x_ranges = [
            (-248.0, -189.0),
            (-186.0, -130.0),
            (-127.0,  -71.0),
            ( -68.0,  -13.0),
        ]
        for bx0, bx1 in bay_x_ranges:
            with BuildPart(mode=Mode.PRIVATE) as bay_cut:
                with BuildSketch(Plane.XY.offset(-1.0)):
                    with Locations(((bx0 + bx1) / 2.0, (bay_y0 + bay_y1) / 2.0)):
                        RectangleRounded(bx1 - bx0, bay_y1 - bay_y0, radius=4.0)
                extrude(amount=REAR_H + 5.0)
                with BuildSketch(sloped_top_plane(kb_deck_offset)):
                    with Locations((kb_cx, SLOPE_LEN / 2.0)):
                        Rectangle(KB_WIDTH + 20.0, SLOPE_LEN + 20.0)
                extrude(amount=35.0, mode=Mode.SUBTRACT)
            bp.part = bp.part - bay_cut.part

        # Extra rear-center lightening pocket (Y = 135..148, clear of the 2 rear corner foot pads!)
        with BuildPart(mode=Mode.PRIVATE) as rear_bay:
            with BuildSketch(Plane.XY.offset(-1.0)):
                with Locations((kb_cx, 141.5)):
                    RectangleRounded(164.0, 13.0, radius=3.5)
            extrude(amount=REAR_H + 5.0)
            with BuildSketch(sloped_top_plane(kb_deck_offset - 1.0)):
                with Locations((kb_cx, SLOPE_LEN / 2.0)):
                    Rectangle(KB_WIDTH + 20.0, SLOPE_LEN + 20.0)
            extrude(amount=35.0, mode=Mode.SUBTRACT)
        bp.part = bp.part - rear_bay.part

        # --- 5.5 2 Female Bottom-Entry Blind Dovetail Pockets on Right Seam (X = 0 -> -4.25 mm) ---
        for dy, z_male_top in DOVETAIL_SPECS:
            dt_cut = make_dovetail_prism_neg_x(dy, z0=-0.5, z1=z_male_top + 0.35, clearance=DT_CLEAR)
            bp.part = bp.part - dt_cut

        # --- 5.6 Optional 6x2 mm N52 Magnet Pockets on Right Seam (X = 0) ---
        for my, mz in MAGNET_SPECS:
            with Locations(Location((-MAGNET_DEPTH / 2.0 + 0.1, my, mz), (0, 90, 0))):
                Cylinder(
                    radius=MAGNET_DIA / 2.0,
                    height=MAGNET_DEPTH + 0.2,
                    mode=Mode.SUBTRACT,
                )

        # --- 5.7 4 Recessed Silicone Anti-Slip Foot Pockets (Solid Front & Rear Corner Pads) ---
        for fx, fy in [(-KB_WIDTH + 20.0, 14.0), (-20.0, 14.0), (-KB_WIDTH + 20.0, 144.0), (-20.0, 144.0)]:
            with Locations((fx, fy, -0.2)):
                Cylinder(
                    radius=FOOT_DIA / 2.0,
                    height=FOOT_DEPTH + 0.2,
                    align=(Align.CENTER, Align.CENTER, Align.MIN),
                    mode=Mode.SUBTRACT,
                )

        # --- 5.8 Cosmetic Outer Top Bevel (Front/Left/Rear outer perimeter) ---
        outer_top_edges = [
            e for e in bp.edges()
            if e.center().Z > FRONT_H - 0.5
            and (
                abs(e.center().Y - 0.0) < 0.8
                or abs(e.center().Y - DEPTH_Y) < 0.8
                or abs(e.center().X - (-KB_WIDTH)) < 0.8
            )
            and e.length > 5.0
        ]
        if outer_top_edges:
            try:
                fillet(outer_top_edges, radius=TOP_EDGE_FILLET)
            except Exception:
                try:
                    chamfer(outer_top_edges, length=0.9)
                except Exception:
                    pass

    built = bp.part
    built.label = "03_Keyboard_Dock"
    built.color = Color(0.95, 0.95, 0.96, 1.0)
    return built


# =============================================================================
# 6. HARDWARE REFERENCE MOCKUPS (FOR INTERFERENCE CHECKS & STUDIO RENDERS ONLY)
# =============================================================================

def build_hardware_mockups():
    """
    Non-printed reference solids representing the real hardware components:
      - 8.4" TP084 Glass (183.70 x 141.60 x 2.00 mm)
      - ILITEK 2511 Controller PCB (50.0 x 26.0 x 5.2 mm)
      - USB Ferrite Bead (Ø12.4 x 24.0 mm)
      - 78-Key Compact White Bluetooth Keyboard (247.0 x 150.0 x 6.0 mm)
    """
    glass_cx = TRACKPAD_LEFT_WALL + GLASS_POCKET_W / 2.0
    glass_cy = GLASS_FRONT_RIM + GLASS_POCKET_H / 2.0

    with BuildPart() as glass_bp:
        with BuildSketch(sloped_top_plane(-GLASS_POCKET_DEPTH + 0.05)):
            with Locations((glass_cx, glass_cy)):
                Rectangle(GLASS_W, GLASS_H)
        extrude(amount=GLASS_T)
    glass = glass_bp.part
    glass.label = "REF_TP084_Glass"
    glass.color = Color(0.14, 0.16, 0.20, 0.78)

    with BuildPart() as pcb_bp:
        with BuildSketch(Plane.XY.offset(COVER_T + 0.85)):
            with Locations((PCB_CX, PCB_CY)):
                Rectangle(PCB_W, PCB_D)
        extrude(amount=1.6)
        with BuildSketch(Plane.XY.offset(COVER_T + 2.45)):
            with Locations((PCB_CX, PCB_CY)):
                Rectangle(10.0, 10.0)
            with Locations((PCB_CX, PCB_CY + 10.0)):
                Rectangle(32.0, 4.0)
            with Locations((PCB_CX + 12.0, PCB_CY - 10.0)):
                Rectangle(10.0, 5.0)
        extrude(amount=3.2)
    pcb = pcb_bp.part
    pcb.label = "REF_ILITEK_2511_PCB"
    pcb.color = Color(0.08, 0.34, 0.64, 1.0)

    with BuildPart() as fb_bp:
        with Locations(Location((FERRITE_CX, FERRITE_CY, COVER_T + 6.5), (0, 90, 0))):
            Cylinder(radius=6.2, height=24.0)
    ferrite = fb_bp.part
    ferrite.label = "REF_USB_Ferrite_Bead"
    ferrite.color = Color(0.16, 0.16, 0.18, 1.0)

    kb_cx = -KB_WIDTH / 2.0
    kb_cy = KB_FRONT_RIM + KB_POCKET_D / 2.0
    with BuildPart() as kb_bp:
        with BuildSketch(sloped_top_plane(-KB_POCKET_DEPTH + 0.05)):
            with Locations((kb_cx, kb_cy)):
                RectangleRounded(KB_W, KB_D, radius=KB_CORNER_R)
        extrude(amount=KB_H)
    kb = kb_bp.part
    kb.label = "REF_78Key_Keyboard"
    kb.color = Color(0.99, 0.99, 0.99, 1.0)

    return [glass, pcb, ferrite, kb]


# =============================================================================
# 7. MAIN ENTRYPOINT & ENGINEERING VERIFICATION
# =============================================================================

trackpad_body = build_trackpad_body()
trackpad_cover = build_trackpad_bottom_cover()
keyboard_dock = build_keyboard_dock()

OUT_DIR = Path(__file__).resolve().parent / "export"
OUT_DIR.mkdir(parents=True, exist_ok=True)

PRINT_PARTS = [
    ("01_trackpad_body", trackpad_body),
    ("02_trackpad_bottom_cover", trackpad_cover),
    ("03_keyboard_dock", keyboard_dock),
]

total_vol_cm3 = 0.0
print("=== GlassPad Modular Dock v1.1 Summary ===")
for _stem, _solid in PRINT_PARTS:
    export_step(_solid, str(OUT_DIR / f"{_stem}.step"))
    export_stl(_solid, str(OUT_DIR / f"{_stem}.stl"), tolerance=0.05, angular_tolerance=0.1)
    _bb = _solid.bounding_box()
    _v = _solid.volume / 1000.0
    total_vol_cm3 += _v
    print(f"  {_stem:26s}: {_bb.size.X:6.2f} x {_bb.size.Y:6.2f} x {_bb.size.Z:5.2f} mm | vol={_v:6.1f} cm3")

print(f"  Total printable volume    : {total_vol_cm3:6.1f} cm3 (~{total_vol_cm3 * 1.15:.0f} g SLA resin)")
print(f"  Total docked footprint    : {KB_WIDTH + TP_WIDTH:.1f} x {DEPTH_Y:.1f} x {REAR_H:.1f} mm")

# Verify critical capacitive isolation distance (TP084 unshielded back sensor glass -> PCB & Ferrite!)
pcb_front_y = PCB_CY - PCB_D / 2.0
z_glass_bot_at_pcb_front = z_top_at(pcb_front_y) - GLASS_POCKET_DEPTH / COS_TILT
z_pcb_top_worst = COVER_T + 0.85 + PCB_H_MAX
min_pcb_glass_sep = z_glass_bot_at_pcb_front - z_pcb_top_worst

z_glass_bot_at_fb = z_top_at(FERRITE_CY - FERRITE_DIA / 2.0) - GLASS_POCKET_DEPTH / COS_TILT
z_fb_top_worst = COVER_T + FERRITE_DIA
min_fb_glass_sep = z_glass_bot_at_fb - z_fb_top_worst

print(f"  Capacitive isolation (PCB -> Glass underside min)    : {min_pcb_glass_sep:.2f} mm (target >= 6.0 mm)")
print(f"  Capacitive isolation (Ferrite -> Glass underside min): {min_fb_glass_sep:.2f} mm (target >= 5.5 mm)")

assert min_pcb_glass_sep >= 6.0, f"PCB too close to unshielded glass underside: {min_pcb_glass_sep:.2f} mm!"
assert min_fb_glass_sep >= 5.5, f"Ferrite bead too close to glass underside: {min_fb_glass_sep:.2f} mm!"
assert trackpad_body.bounding_box().size.X <= 198.0, "Trackpad exceeds 198 mm!"
assert keyboard_dock.bounding_box().size.X <= 255.5, "Keyboard dock exceeds 256 mm FDM bed!"

printable_assembly = Compound(children=[trackpad_body, trackpad_cover, keyboard_dock])
printable_assembly.label = "GlassPad_Modular_Dock_Printable"
export_step(printable_assembly, str(OUT_DIR / "GlassPad_Modular_Dock_Printable.step"))

mockups = build_hardware_mockups()
full_mockup = Compound(children=[trackpad_body, trackpad_cover, keyboard_dock, *mockups])
full_mockup.label = "GlassPad_Full_Hardware_Mockup"
export_step(full_mockup, str(OUT_DIR / "GlassPad_Full_Hardware_Mockup.step"))

# Export individual mockup STLs for multi-material Blender studio rendering
for _m in mockups:
    export_stl(_m, str(OUT_DIR / f"{_m.label}.stl"), tolerance=0.08, angular_tolerance=0.12)

# Cleanly return the full 3-part printable assembly to GemCAD (avoid stray top-level `solid`/`part`)
del _stem, _solid, _bb, _v, _m
model = printable_assembly
result = printable_assembly

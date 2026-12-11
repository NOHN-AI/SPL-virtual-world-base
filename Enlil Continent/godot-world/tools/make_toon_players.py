"""Build the two gold-haired player GLBs from hand-authored shapes and the source rigs.

Run with Python, NumPy and Pillow. The Hyper3D files supply bind poses and motion
only. The mesh, palette, skin weights and player-facing details are built here.
"""

import io
import json
import math
import struct
from pathlib import Path

import numpy as np
from PIL import Image


WORLD = Path(__file__).resolve().parents[1]
RIG_FILES = {
    "male": "20261127-183948-rig-model",
    "female": "20261127-184317-rig-model",
}
COLORS = {
    "skin": "edb18f", "ear": "cf856c", "nose": "e9a584", "lip": "a75d50",
    "white": "fff3da", "ink": "422a24", "iris": "5c9653", "pupil": "233e34",
    "glint": "ffffff", "brow": "9a5e28", "hair_base": "bb762c",
    "hair": "e9ac47", "hair_light": "f8ca69", "hair_shadow": "dca041",
    "shirt": "ece4cc", "linen": "d3c6ac", "vest": "956038", "vest_edge": "573822",
    "seam": "c28b56", "leather": "683e27", "boot": "7d4f34", "boot_top": "925e3c",
    "sole": "3f2b25", "trousers": "62564c", "cape": "4a4b4b", "cape_fold": "414344",
    "cape_edge": "646365", "cape_lining": "3e3b40", "brass": "dbad56", "iron": "a7a7a5",
}
PALETTE = {color: i for i, color in enumerate(COLORS)}
FRONT = np.array((0., 0., 1.))
UP = np.array((0., 1., 0.))


def unit(vector):
    return vector / np.linalg.norm(vector)


def blend(first, second, ratio=0.5):
    return ((first, 1.0 - ratio), (second, ratio))


class Rig:
    def __init__(self, gender):
        path = WORLD.parent / "models-3d" / RIG_FILES[gender] / "base_basic_shaded.glb"
        with path.open("rb") as stream:
            magic, version, _ = struct.unpack("<4sII", stream.read(12))
            size, kind = struct.unpack("<I4s", stream.read(8))
            if (magic, version, kind) != (b"glTF", 2, b"JSON"):
                raise ValueError(f"Invalid rig GLB: {path}")
            self.doc = json.loads(stream.read(size))
            size, kind = struct.unpack("<I4s", stream.read(8))
            if kind != b"BIN\0":
                raise ValueError(f"Missing rig data: {path}")
            self.binary = stream.read(size)
        skin = self.doc["skins"][0]
        self.indices = {self.doc["nodes"][node]["name"]: i for i, node in enumerate(skin["joints"])}
        accessor = self.doc["accessors"][skin["inverseBindMatrices"]]
        view = self.doc["bufferViews"][accessor["bufferView"]]
        offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        matrices = np.frombuffer(self.binary, dtype="<f4", count=accessor["count"] * 16, offset=offset)
        self.bind = np.linalg.inv(matrices.reshape(-1, 4, 4).transpose(0, 2, 1))[:, :3, 3]

    def at(self, name):
        return self.bind[self.indices[name]].astype(float)


class Mesh:
    def __init__(self, rig):
        self.rig = rig
        self.points = []
        self.normals = []
        self.uvs = []
        self.joints = []
        self.weights = []
        self.faces = []

    def add(self, points, faces, color, bindings):
        faces = np.asarray(faces)
        used, indices = np.unique(faces, return_inverse=True)
        faces = indices.reshape(faces.shape)
        points = np.asarray(points, dtype=float)[used]
        normals = np.zeros_like(points)
        a, b, c = points[faces].transpose(1, 0, 2)
        face_normals = np.cross(b - a, c - a)
        for column in faces.T:
            np.add.at(normals, column, face_normals)
        normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-12)
        self.faces.extend(faces + len(self.points))
        self.points.extend(points)
        self.normals.extend(normals)
        self.uvs.extend([((PALETTE[color] + 0.5) / len(PALETTE), 0.5)] * len(points))
        if isinstance(bindings, str):
            bindings = [bindings] * len(points)
        else:
            bindings = [bindings[i] for i in used]
        for binding in bindings:
            pair = [(binding, 1.0)] if isinstance(binding, str) else binding
            joints = [self.rig.indices[name] for name, weight in pair]
            weights = [weight for name, weight in pair]
            self.joints.append(joints + [0] * (4 - len(joints)))
            self.weights.append(weights + [0.] * (4 - len(weights)))

    def tube(self, centers, radii, color, bindings, sides=16):
        centers = np.asarray(centers, dtype=float)
        angles = np.arange(sides) * (math.tau / sides)
        vertices, triangles = [], []
        for k, ((width, depth), center) in enumerate(zip(radii, centers)):
            aim = unit(centers[min(k + 1, len(centers) - 1)] - centers[max(0, k - 1)])
            reference = UP if abs(aim @ FRONT) > 0.92 else FRONT
            right = unit(np.cross(aim, reference))
            forward = np.cross(right, aim)
            vertices.extend(center + width * np.cos(angles[:, None]) * right
                            + depth * np.sin(angles[:, None]) * forward)
        for k in range(len(centers) - 1):
            for j in range(sides):
                a = k * sides + j
                b = k * sides + (j + 1) % sides
                triangles.extend(((a, a + sides, b + sides), (a, b + sides, b)))
        start = len(vertices)
        vertices.extend((centers[0], centers[-1]))
        end_ring = (len(centers) - 1) * sides
        for j in range(sides):
            i = (j + 1) % sides
            triangles.extend(((start, j, i), (start + 1, end_ring + i, end_ring + j)))
        if not isinstance(bindings, str):
            bindings = [weight for weight in bindings for _ in range(sides)] + [bindings[0], bindings[-1]]
        self.add(vertices, triangles, color, bindings)

    def oval(self, center, size, color, binding, angle=0., sides=20):
        center = np.asarray(center)
        width, height, depth = size
        points, faces = [], []
        for phi in np.linspace(-math.pi / 2, math.pi / 2, 11)[1:-1]:
            for theta in np.arange(sides) * math.tau / sides:
                x = width * math.cos(phi) * math.cos(theta)
                y = height * math.sin(phi)
                z = depth * math.cos(phi) * math.sin(theta)
                points.append(center + (x * math.cos(angle) + z * math.sin(angle), y,
                                        z * math.cos(angle) - x * math.sin(angle)))
        bottom, top = len(points), len(points) + 1
        points.extend((center - height * UP, center + height * UP))
        for i in range(sides):
            j = (i + 1) % sides
            faces.extend(((bottom, i, j), (top, 8 * sides + j, 8 * sides + i)))
            for k in range(8):
                a, b = i + k * sides, j + k * sides
                faces.extend(((a, a + sides, b + sides), (a, b + sides, b)))
        self.add(points, faces, color, binding)

    def thread(self, points, width, color, binding):
        self.tube(points, [(width, width)] * len(points), color, binding, sides=8)


def make_clothes(mesh, female):
    rig = mesh.rig
    hip = rig.at("Hips")
    waist_y = hip[1] + (0.153 if female else 0.166)
    neck_y = rig.at("Neck")[1]
    chest_y = neck_y - 0.118
    rows = [
        (hip[1] - .022, .167 if female else .187, .102, "Hips"),
        (hip[1] + .035, .169 if female else .183, .111, "Hips"),
        (waist_y, .128 if female else .170, .093, blend("Spine", "Spine1", .33)),
        (chest_y, .173 if female else .226, .112 if female else .111, "Spine2"),
        (neck_y - .058, .163 if female else .203, .094, "Spine2"),
        (neck_y + .007, .077, .065, "Spine2"),
    ]
    z = float(rig.at("Spine2")[2])
    mesh.tube([(0, y, z) for y, w, d, bone in rows], [(w, d) for y, w, d, bone in rows],
              "vest", [bone for y, w, d, bone in rows], sides=36)
    profile = np.array([row[:3] for row in rows])

    def vest_front(x, y, offset=0.):
        width = np.interp(y, profile[:, 0], profile[:, 1])
        depth = np.interp(y, profile[:, 0], profile[:, 2])
        return z + depth * math.sqrt(max(.08, 1. - (x / width) ** 2)) + offset

    y_samples = np.linspace(waist_y - .060, neck_y + .005, 14)
    shirt = []
    for y in y_samples:
        width = np.interp(y, [y_samples[0], chest_y - .075, chest_y + .035, neck_y], [.045, .035, .083, .061])
        shirt.extend((x, y, vest_front(x, y, .006)) for x in np.linspace(-width, width, 9))
    faces = []
    for i in range(len(y_samples) - 1):
        for j in range(8):
            a = 9 * i + j
            faces.extend(((a, a + 1, a + 10), (a, a + 10, a + 9)))
    shirt_weights = [blend("Spine", "Spine2", min(1., (i + 1.) / 7.)) for i in range(len(y_samples))]
    mesh.add(shirt, faces, "shirt", [weight for weight in shirt_weights for _ in range(9)])
    for edge in (0, 8):
        mesh.tube(shirt[edge::9], [(.004, .004)] * len(y_samples), "vest_edge", shirt_weights, sides=8)

    for sign in (-1, 1):
        lapel = [(sign * x, y, vest_front(sign * x, y, .010)) for x, y in
                 ((.061, neck_y + .003), (.043, neck_y - .049), (.019, neck_y - .075))]
        mesh.tube(lapel, ((.011, .0035), (.011, .0035), (.004, .003)), "linen", "Spine2", sides=8)

    belt_y = hip[1] + .049
    belt_width = .172 if female else .186
    mesh.tube([(0, belt_y + dy, z) for dy in (-.039, -.033, .012, .017)],
              [(belt_width - .002, .108), (belt_width + .004, .118),
               (belt_width + .003, .118), (belt_width - .002, .109)], "leather", "Hips", sides=32)
    front = z + .123
    buckle = [(-.026, belt_y - .025, front), (.026, belt_y - .025, front),
              (.026, belt_y + .008, front), (-.026, belt_y + .008, front)]
    for i, start in enumerate(buckle):
        mesh.thread((start, buckle[(i + 1) % 4]), .0043, "brass", "Hips")
    mesh.thread(((-.016, belt_y - .009, front + .002), (.020, belt_y - .010, front + .002)),
                .0026, "brass", "Hips")

    px = belt_width * .74
    mesh.oval((px, belt_y - .054, z + .086), (.057, .062, .039), "boot", "Hips")
    mesh.oval((px + .004, belt_y - .025, z + .112), (.052, .027, .021), "boot_top", "Hips")
    mesh.oval((px, belt_y - .036, z + .134), (.007, .007, .003), "brass", "Hips", sides=12)

    if not female:
        # Sword in its scabbard, hung off the left hip.
        hilt = np.array((-.216, belt_y + .098, z + .015))
        guard = np.array((-.202, belt_y + .022, z - .015))
        sheath_tip = np.array((-.141, belt_y - .378, z - .236))
        mesh.tube((guard, guard * .78 + sheath_tip * .22, sheath_tip),
                  ((.028, .017), (.023, .015), (.013, .010)), "vest_edge", "Hips", sides=10)
        mesh.thread((hilt, guard), .012, "leather", "Hips")
        mesh.thread((guard + (-.044, .006, 0), guard + (.044, -.006, 0)), .008, "iron", "Hips")
        mesh.oval(hilt, (.017, .012, .015), "brass", "Hips", sides=12)

    return z, neck_y, hip[1]


def make_limbs(mesh, female):
    for side in ("Left", "Right"):
        rig = mesh.rig
        arm, elbow, wrist = (rig.at(side + name) for name in ("Arm", "ForeArm", "Hand"))
        under = unit(elbow - arm)
        hand_dir = unit(wrist - elbow)
        sleeve_start = arm - .057 * under
        mesh.tube((sleeve_start, arm - .007 * under, arm + .074 * under, elbow - .017 * under,
                   elbow + .011 * hand_dir),
                  ((.064, .076), (.077, .079), (.066, .069), (.051, .054), (.048, .048)),
                  "shirt", ["Spine2", side + "Arm", side + "Arm", blend(side + "Arm", side + "ForeArm"),
                            side + "ForeArm"])
        mesh.tube((elbow - .014 * hand_dir, elbow + .004 * hand_dir, elbow + .017 * hand_dir),
                  ((.052, .054), (.057, .054), (.048, .049)), "linen",
                  [blend(side + "Arm", side + "ForeArm"), side + "ForeArm", side + "ForeArm"])
        mesh.tube((elbow + .009 * hand_dir, elbow + .067 * hand_dir, wrist - .022 * hand_dir, wrist),
                  ((.043, .045), (.048, .043), (.029, .027), (.025, .024)), "skin",
                  [side + "ForeArm", side + "ForeArm", blend(side + "ForeArm", side + "Hand", .22), side + "Hand"])
        mesh.tube((wrist - .033 * hand_dir, wrist - .010 * hand_dir, wrist + .009 * hand_dir),
                  ((.034, .030), (.035, .030), (.029, .028)), "leather",
                  [side + "ForeArm", blend(side + "ForeArm", side + "Hand"), side + "Hand"], sides=14)
        mesh.tube((wrist - .010 * hand_dir, wrist + .028 * hand_dir, wrist + .060 * hand_dir,
                   wrist + .079 * hand_dir), ((.027, .024), (.038, .029), (.031, .022), (.014, .014)),
                  "skin", side + "Hand", sides=16)
        thumb = wrist + .035 * hand_dir + .020 * FRONT
        mesh.oval(thumb + (.001, .009, .009), (.020, .028, .018), "skin", side + "Hand", sides=14)

        thigh, knee, ankle, toe = (rig.at(side + name) for name in ("UpLeg", "Leg", "Foot", "ToeBase"))
        bottom = knee * .39 + ankle * .61
        trousers_top = thigh + .103 * UP
        if female:
            # Keep the trouser ends under the vest and belt in this rig's higher hip pose.
            trousers_top = thigh * .84 + rig.at("Hips") * .16 + .049 * UP - .023 * FRONT
        mesh.tube((trousers_top, thigh, (thigh + knee) / 2, knee + .035 * UP,
                   knee - .067 * UP, bottom - .029 * UP),
                  ((.074, .067) if female else (.090, .097), (.093, .092),
                   (.076, .082), (.060, .067), (.063, .062), (.054, .051)),
                  "trousers", ["Hips", side + "UpLeg", side + "UpLeg", blend(side + "UpLeg", side + "Leg", .35),
                               side + "Leg", side + "Leg"])
        mesh.tube((bottom + .008 * UP, bottom - .031 * UP, (bottom + ankle) / 2,
                   ankle + .023 * UP, ankle - .036 * UP),
                  ((.065, .065), (.064, .063), (.058, .062), (.052, .055), (.057, .066)),
                  "boot", [side + "Leg", side + "Leg", side + "Leg", blend(side + "Leg", side + "Foot"), side + "Foot"])
        mesh.tube((bottom + .011 * UP, bottom + .002 * UP, bottom - .028 * UP),
                  ((.066, .065), (.070, .067), (.065, .064)), "boot_top", side + "Leg")
        heel = ankle + (0., -.090, -.031)
        toe_end = toe + (0., -.012, .041)
        foot = (heel, ankle + (0., -.075, .018), toe + (0., -.004, -.020), toe_end)
        foot_weights = [side + "Foot", side + "Foot", blend(side + "Foot", side + "ToeBase"), side + "ToeBase"]
        mesh.tube(foot, ((.046, .047), (.063, .054), (.063, .035), (.044, .024)), "boot", foot_weights)
        mesh.tube([p - (.0, .033, .0) for p in foot],
                  ((.046, .016), (.065, .016), (.065, .017), (.047, .012)), "sole", foot_weights)
        for t in (.23, .38, .53, .68):
            x, y, z = bottom * (1. - t) + ankle * t
            mesh.thread(((x - .022, y + .009, z + .063), (x + .022, y - .009, z + .062)),
                        .0028, "seam", side + "Leg")


def make_cape(mesh, female, center_z, neck_y, hip_y):
    shoulder = .198 if female else .243
    hem_y = hip_y - (.45 if female else .09)
    columns = 24
    rows = 13
    points, faces, back_faces, bindings = [], [], [], []
    for i in range(rows):
        along = i / (rows - 1)
        for j in range(columns + 1):
            across = 2 * j / columns - 1
            spread = shoulder * (1. + .10 * math.sin(math.pi * along) + .19 * along)
            x = spread * across
            y = (neck_y + .021) * (1 - along) + hem_y * along
            y -= .070 * abs(across) * (1 - along)
            y += .077 * abs(across) ** 5 * along ** 4
            z = center_z - (.102 + .178 * along) * (1. - .37 * across * across)
            z += .012 * math.cos(across * 3.4 * math.pi) * (0.5 + .5 * along)
            points.append((x, y, z))
            bindings.append(blend("Spine2", "Hips", min(.85, along * .92)))
    for i in range(rows - 1):
        for j in range(columns):
            a = i * (columns + 1) + j
            b = a + columns + 1
            tris = ((a, a + 1, b + 1), (a, b + 1, b))
            if j in (4, 9, 10, 15, 19):
                back_faces.extend(tris)
            else:
                faces.extend(tris)
    front = [tuple(reversed(tri)) for tri in faces + back_faces]
    mesh.add(points, faces, "cape", bindings)
    mesh.add(points, back_faces, "cape_fold", bindings)
    mesh.add([(x, y, z + .0035) for x, y, z in points], front, "cape_lining", bindings)
    for j in (0, columns):
        edge = points[j::columns + 1]
        edge_weights = [bindings[i] for i in range(j, len(points), columns + 1)]
        mesh.tube(edge, [(.0048, .0048)] * rows, "cape_edge", edge_weights, sides=8)

    # Padded cape collar and small fasteners at the shoulders.
    for sign in (-1, 1):
        collar = [(sign * x, neck_y + y, center_z + z) for x, y, z in
                  ((.065, .025, .025), (.104, .006, .064), (shoulder * .79, -.037, .051),
                   (shoulder * .97, -.064, -.020), (shoulder * .81, -.044, -.087))]
        mesh.tube(collar, ((.017, .026), (.032, .040), (.054, .031), (.044, .031), (.034, .019)),
                  "cape", "Spine2", sides=16)
        mesh.oval((sign * .108, neck_y - .031, center_z + .099), (.013, .014, .006), "brass", "Spine2")


def make_head(mesh, female):
    head = mesh.rig.at("Head")
    x = float(head[0])
    z = float(head[2])
    neck = mesh.rig.at("Neck")
    mesh.tube((neck - .026 * UP, neck + .020 * UP, head + .003 * UP),
              ((.059, .054), (.047, .047), (.065, .055)), "skin", ["Spine2", "Neck", "Head"])
    jaw = .643 if female else .638
    rows = [(jaw, .014, .034, .013), (jaw + .014, .050, .063, .012),
            (jaw + .040, .079, .085, .008), (jaw + .075, .102, .101, .007),
            (jaw + .125, .118, .108, .009), (jaw + .170, .119, .110, .003),
            (jaw + .221, .115, .106, -.005), (jaw + .270, .085, .084, -.010),
            (jaw + .296, .036, .035, -.014), (jaw + .303, .009, .012, -.014)]
    if not female:
        rows = [(y, w * 1.045, d, dz) for y, w, d, dz in rows]
    mesh.tube([(x, y, z + dz) for y, w, d, dz in rows], [(w, d) for y, w, d, dz in rows],
              "skin", "Head", sides=40)

    for sign in (-1, 1):
        mesh.oval((x + sign * .117, jaw + .107, z - .004), (.022, .032, .020), "skin", "Head")
        mesh.oval((x + sign * .127, jaw + .107, z + .011), (.011, .017, .007), "ear", "Head")
        ex, ey = x + sign * .054, jaw + .137
        ez = z + .104
        angle = sign * .31
        mesh.oval((ex, ey + .002, ez), (.040, .020 if female else .017, .013), "ink", "Head", angle)
        mesh.oval((ex, ey - .001, ez + .004), (.037, .016 if female else .013, .012), "white", "Head", angle)
        ix, iz = ex - sign * .003, ez + .015
        mesh.oval((ix, ey + .001, iz), (.014, .015 if female else .013, .006), "iris", "Head", angle)
        mesh.oval((ix, ey + .001, iz + .005), (.007, .011 if female else .009, .004), "pupil", "Head", angle)
        mesh.oval((ix - .004, ey + .006, iz + .008), (.004, .0034, .0015), "glint", "Head", angle, sides=12)
        brow = [(ex - sign * .033, ey + .031, ez + .009), (ex, ey + .041, ez + .008),
                (ex + sign * .031, ey + .036, ez - .007)]
        mesh.tube(brow, ((.003, .003), (.006, .005), (.0026, .0026)), "brow", "Head", sides=10)

    mesh.oval((x, jaw + .105, z + .115), (.017, .026, .018), "nose", "Head")
    mouth_z = z + .103
    mesh.tube(((x - .021, jaw + .064, mouth_z - .006), (x - .004, jaw + .061, mouth_z),
               (x + .012, jaw + .062, mouth_z), (x + .022, jaw + .066, mouth_z - .005)),
              ((.0016, .0018), (.0026, .0028), (.0023, .0024), (.0016, .0016)), "lip", "Head", sides=10)

    def hair_lock(points, sizes, color):
        mesh.tube([(x + dx, y, z + dz) for dx, y, dz in points], sizes, color, "Head", sides=14)

    # Sculpted cap with a higher forehead and a lower nape.
    cap, faces = [], []
    sides = 40
    for i in range(15):
        for j in range(sides):
            theta = math.tau * j / sides
            frontness = math.sin(theta)
            end = 1.78 - .47 * frontness + .07 * math.cos(3 * theta)
            phi = .012 + i * (end - .012) / 14
            cap.append((x + .132 * math.sin(phi) * math.cos(theta),
                        jaw + .167 + .154 * math.cos(phi),
                        z - .010 + .130 * math.sin(phi) * frontness))
    cap.append((x, jaw + .322, z - .010))
    for j in range(sides):
        n = (j + 1) % sides
        faces.append((len(cap) - 1, n, j))
        for i in range(14):
            a, b = i * sides + j, i * sides + n
            faces.extend(((a, b, b + sides), (a, b + sides, a + sides)))
    mesh.add(cap, faces, "hair_base", "Head")

    if female:
        for sign in (-1, 1):
            for i in range(3):
                w = (.032, .037, .032)[i]
                hair_lock([(sign * (.015 + .020 * i), .932 - .009 * i, .091),
                           (sign * (.053 + .021 * i), .893 - .011 * i, .131 - .006 * i),
                           (sign * (.088 + .017 * i), .851 - .020 * i, .125 - .012 * i),
                           (sign * (.093 + .011 * i), .820 - .020 * i, .107 - .011 * i)],
                          ((.015, .013), (w, .019), (w * .65, .011), (.0028, .0031)),
                          ("hair_light", "hair", "hair_shadow")[i])
            hair_lock([(sign * .107, .865, .057), (sign * .131, .778, .063),
                       (sign * .136, .695, .070), (sign * .121, .619, .100), (sign * .158, .556, .083)],
                      ((.025, .022), (.037, .021), (.024, .017), (.020, .012), (.0028, .003)), "hair")
        mesh.oval((x, .853, z - .145), (.041, .037, .038), "leather", "Head")
        for i in range(5):
            s = (i - 2) * .026
            hair_lock([(s * .44, .877, -.152), (s * .72, .855, -.227),
                       (s, .783, -.251 - abs(s) * .2), (s + .013, .665, -.248),
                       (s + .057, .536 + abs(s) * .9, -.235 - abs(s) * .38),
                       (s + .085, .467 + abs(s), -.246)],
                      ((.020, .021), (.031, .027), (.035, .023), (.030, .022), (.025, .016), (.003, .003)),
                      ("hair_shadow", "hair", "hair_light", "hair", "hair_shadow")[i])
    else:
        for i in range(7):
            s = (i - 3) * .031
            hair_lock([(s * .72, .924 + .005 * (i % 3), .045),
                       (s - .012, .949 - abs(s) * .24, .092),
                       (s + .015, .888 - abs(s) * .24, .141 - abs(s) * .24),
                       (s + .030, .813 + .012 * ((i + 1) % 3) - abs(s) * .27, .123 - abs(s) * .35)],
                      ((.032, .024), (.032, .027), (.024, .016), (.002, .002)),
                      ("hair_light", "hair", "hair_shadow")[i % 3])
        for sign in (-1, 1):
            hair_lock([(sign * .068, .914, -.069), (sign * .100, .918, -.041),
                       (sign * .130, .886, .008), (sign * .159, .859, -.018)],
                      ((.030, .033), (.032, .028), (.025, .016), (.002, .004)), "hair")
            hair_lock([(sign * .106, .858, -.007), (sign * .133, .810, .022),
                       (sign * .120, .770, .033), (sign * .121, .734, .031)],
                      ((.023, .027), (.024, .019), (.015, .012), (.002, .002)), "hair_shadow")
        hair_lock([(-.061, .902, -.046), (-.057, .964, -.021), (-.082, .994, -.036), (-.100, 1.003, -.050)],
                  ((.036, .027), (.041, .022), (.025, .017), (.003, .003)), "hair_light")
        hair_lock([(0., .927, -.055), (.035, .966, -.052), (.045, .993, -.078), (.028, 1.014, -.102)],
                  ((.044, .022), (.034, .024), (.021, .015), (.003, .003)), "hair")
        for i in range(5):
            s = (i - 2) * .038
            hair_lock([(s * .61, .946, -.050), (s, .900, -.108 + abs(s) * .29),
                       (s + .013, .831, -.141 + abs(s) * .42),
                       (s + .009, .731 + abs(s) * .44, -.119 + abs(s) * .24)],
                      ((.022, .018), (.034, .024), (.028, .016), (.003, .003)),
                      "hair" if i % 2 else "hair_shadow")


class Export:
    def __init__(self, rig):
        self.binary = bytearray()
        source = rig.doc
        self.doc = {key: source[key] for key in ("scene", "scenes", "nodes", "skins", "animations")}
        self.doc.update(asset={"version": "2.0", "generator": "Enlil player character tool"},
                        bufferViews=[], accessors=[])
        kept = {}

        def copy_accessor(index):
            if index not in kept:
                accessor = source["accessors"][index].copy()
                view = source["bufferViews"][accessor["bufferView"]]
                start = view.get("byteOffset", 0)
                accessor["bufferView"] = self.add_view(rig.binary[start:start + view["byteLength"]])
                kept[index] = len(self.doc["accessors"])
                self.doc["accessors"].append(accessor)
            return kept[index]

        skin = self.doc["skins"][0]
        skin["inverseBindMatrices"] = copy_accessor(skin["inverseBindMatrices"])
        for animation in self.doc["animations"]:
            for sampler in animation["samplers"]:
                sampler["input"] = copy_accessor(sampler["input"])
                sampler["output"] = copy_accessor(sampler["output"])

    def add_view(self, payload, target=None):
        self.binary.extend(b"\0" * (-len(self.binary) % 4))
        view = {"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(payload)}
        if target is not None:
            view["target"] = target
        self.binary.extend(payload)
        self.doc["bufferViews"].append(view)
        return len(self.doc["bufferViews"]) - 1

    def add_array(self, values, dtype, kind, position=False):
        values = np.asarray(values, dtype=dtype)
        accessor = {"bufferView": self.add_view(values.tobytes(), 34963 if kind == "SCALAR" else 34962),
                    "componentType": {"<f4": 5126, "<u2": 5123, "<u4": 5125}[dtype],
                    "count": len(values), "type": kind}
        if position:
            accessor.update(min=values.min(axis=0).tolist(), max=values.max(axis=0).tolist())
        self.doc["accessors"].append(accessor)
        return len(self.doc["accessors"]) - 1

    def write(self, mesh, path):
        palette = Image.new("RGB", (len(COLORS) * 8, 8))
        for i, hex_value in enumerate(COLORS.values()):
            palette.paste(tuple(bytes.fromhex(hex_value)), (i * 8, 0, (i + 1) * 8, 8))
        payload = io.BytesIO()
        palette.save(payload, format="PNG")
        self.doc.update(images=[{"bufferView": self.add_view(payload.getvalue()), "mimeType": "image/png"}],
                        textures=[{"source": 0}],
                        materials=[{"name": "Player palette", "emissiveTexture": {"index": 0},
                                    "emissiveFactor": [.16, .16, .16], "pbrMetallicRoughness": {
                            "baseColorTexture": {"index": 0}, "metallicFactor": 0., "roughnessFactor": .95}}])
        attrs = {
            "POSITION": self.add_array(mesh.points, "<f4", "VEC3", position=True),
            "NORMAL": self.add_array(mesh.normals, "<f4", "VEC3"),
            "TEXCOORD_0": self.add_array(mesh.uvs, "<f4", "VEC2"),
            "JOINTS_0": self.add_array(mesh.joints, "<u2", "VEC4"),
            "WEIGHTS_0": self.add_array(mesh.weights, "<f4", "VEC4"),
        }
        indices = self.add_array(np.asarray(mesh.faces).reshape(-1), "<u4", "SCALAR")
        self.doc["meshes"] = [{"name": path.stem, "primitives": [{"attributes": attrs, "indices": indices,
                                                                  "material": 0}]}]
        self.binary.extend(b"\0" * (-len(self.binary) % 4))
        self.doc["buffers"] = [{"byteLength": len(self.binary)}]
        json_chunk = json.dumps(self.doc, separators=(",", ":")).encode()
        json_chunk += b" " * (-len(json_chunk) % 4)
        header = struct.pack("<4sII", b"glTF", 2, 28 + len(json_chunk) + len(self.binary))
        with path.open("wb") as out:
            out.write(header)
            out.write(struct.pack("<I4s", len(json_chunk), b"JSON"))
            out.write(json_chunk)
            out.write(struct.pack("<I4s", len(self.binary), b"BIN\0"))
            out.write(self.binary)


def main():
    for gender in RIG_FILES:
        rig = Rig(gender)
        mesh = Mesh(rig)
        female = gender == "female"
        cape_anchor = make_clothes(mesh, female)
        make_limbs(mesh, female)
        make_cape(mesh, female, *cape_anchor)
        make_head(mesh, female)
        path = WORLD / "assets" / "chars" / f"player_{gender}_toon.glb"
        Export(rig).write(mesh, path)
        print(f"{path.name}: {len(mesh.points):,} vertices, {len(mesh.faces):,} triangles, {path.stat().st_size:,} bytes")


if __name__ == "__main__":
    main()

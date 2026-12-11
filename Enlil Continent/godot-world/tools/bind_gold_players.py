"""Bind the painted Enlil player models to the existing motion rigs.

Run from any directory with Python, NumPy and Pillow. The animated toon
players supply the bone hierarchy and motion. The painted models supply
the visible geometry and materials.
"""
import argparse
import io
import json
from pathlib import Path
import struct

import numpy as np
from PIL import Image


WORLD = Path(__file__).resolve().parents[1]
ASSETS = WORLD / "assets" / "chars"
SOURCE = WORLD.parent / "models-3d" / "player-cloud"
DIMS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
DTYPES = {5123: "<u2", 5125: "<u4", 5126: "<f4"}
MOVES = {"human_000025": "happy", "human_000049": "run",
         "human_000069": "walk", "human_000090": "idle"}


class Glb:
    def __init__(self, path):
        raw = path.read_bytes()
        magic, version, length, size, tag = struct.unpack_from("<4sIII4s", raw)
        if (magic, version, length, tag) != (b"glTF", 2, len(raw), b"JSON"):
            raise ValueError(f"Invalid GLB: {path}")
        self.doc = json.loads(raw[20:20 + size])
        self.data = bytearray(raw[28 + size:])

    def view(self, index):
        view = self.doc["bufferViews"][index]
        start = view.get("byteOffset", 0)
        return self.data[start:start + view["byteLength"]]

    def array(self, index):
        accessor = self.doc["accessors"][index]
        cols = DIMS[accessor["type"]]
        return np.frombuffer(self.view(accessor["bufferView"]),
                             dtype=DTYPES[accessor["componentType"]],
                             count=accessor["count"] * cols,
                             offset=accessor.get("byteOffset", 0)).reshape(-1, cols)

    def append(self, array, component, kind, *, vertex=False, bounds=False):
        values = np.ascontiguousarray(array, dtype=DTYPES[component])
        self.data.extend(b"\0" * (-len(self.data) % 4))
        view = {"buffer": 0, "byteOffset": len(self.data), "byteLength": values.nbytes}
        if vertex:
            view["target"] = 34962
        view_id = len(self.doc["bufferViews"])
        self.doc["bufferViews"].append(view)
        self.data.extend(values.tobytes())
        accessor = {"bufferView": view_id, "componentType": component,
                    "count": len(values), "type": kind}
        if bounds:
            accessor.update(min=values.reshape(len(values), -1).min(0).tolist(),
                            max=values.reshape(len(values), -1).max(0).tolist())
        self.doc["accessors"].append(accessor)
        return len(self.doc["accessors"]) - 1

    def encode(self):
        self.data.extend(b"\0" * (-len(self.data) % 4))
        self.doc["buffers"] = [{"byteLength": len(self.data)}]
        descriptor = json.dumps(self.doc, separators=(",", ":"), allow_nan=False).encode()
        descriptor += b" " * (-len(descriptor) % 4)
        return (struct.pack("<4sIII4s", b"glTF", 2, 28 + len(descriptor) + len(self.data),
                            len(descriptor), b"JSON") + descriptor
                + struct.pack("<I4s", len(self.data), b"BIN\0") + self.data)


def unit(v):
    return v / np.linalg.norm(v)


def aligned(source, target):
    u, v = unit(source), unit(target)
    cross = np.cross(u, v)
    x, y, z = cross
    skew = np.array(((0, -z, y), (z, 0, -x), (-y, x, 0)))
    return np.eye(3) + skew + skew @ skew / (1 + np.dot(u, v))


def rotation(q):
    x, y, z, w = np.moveaxis(q, -1, 0)
    return np.stack((1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w),
                     2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w),
                     2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)), -1).reshape((*q.shape[:-1], 3, 3))


def quaternion(matrix):
    # Recover the rotation from the symmetric quaternion outer-product matrix.
    m = matrix
    eigen = np.array([
        [m[0,0]-m[1,1]-m[2,2], m[0,1]+m[1,0], m[0,2]+m[2,0], m[2,1]-m[1,2]],
        [m[0,1]+m[1,0], m[1,1]-m[0,0]-m[2,2], m[1,2]+m[2,1], m[0,2]-m[2,0]],
        [m[0,2]+m[2,0], m[1,2]+m[2,1], m[2,2]-m[0,0]-m[1,1], m[1,0]-m[0,1]],
        [m[2,1]-m[1,2], m[0,2]-m[2,0], m[1,0]-m[0,1], np.trace(m)],
    ])
    result = np.linalg.eigh(eigen)[1][:, -1]
    return result if result[-1] >= 0 else -result


def ease(low, high, value):
    t = np.clip((value-low)/(high-low), 0., 1.)
    return t*t*(3.-2.*t)


def joint_guides(gender):
    """Landmarks measured in the painted models, with +Z facing forward."""
    if gender == "male":
        core = ((.010,.075,.035),(.012,.205,.032),(.013,.341,.025),
                (.018,.465,.018),(.027,.600,.022),(.027,.699,.025))
        sides = [
            ((.085,.547,.020),(.188,.475,.024),(.286,.165,.047),(.305,-.032,.096),(.306,-.137,.115),
             (.125,.035,.054),(.197,-.423,.064),(.247,-.858,.014),(.278,-.947,.149),(.307,-.961,.214)),
            ((-.068,.547,.020),(-.194,.466,.035),(-.276,.161,.047),(-.281,-.033,.091),(-.277,-.142,.117),
             (-.110,.035,.052),(-.142,-.422,.061),(-.156,-.858,.027),(-.178,-.947,.154),(-.201,-.961,.218)),
        ]
    else:
        core = ((-.008,.091,.074),(-.004,.207,.063),(-.007,.338,.076),
                (-.009,.474,.075),(-.007,.602,.070),(-.007,.719,.071))
        sides = [
            ((.072,.537,.075),(.164,.456,.104),(.219,.155,.146),(.239,-.032,.166),(.245,-.135,.184),
             (.097,.032,.092),(.163,-.416,.112),(.224,-.855,.083),(.248,-.947,.198),(.269,-.964,.267)),
            ((-.085,.536,.081),(-.177,.453,.063),(-.248,.152,.088),(-.268,-.037,.154),(-.268,-.135,.180),
             (-.113,.032,.083),(-.142,-.418,.079),(-.156,-.850,.062),(-.181,-.944,.169),(-.204,-.963,.230)),
        ]
    names = ("Hips", "Spine", "Spine1", "Spine2", "Neck", "Head")
    result = dict(zip(names, map(np.array, core)))
    parts = ("Shoulder", "Arm", "ForeArm", "Hand", "Fingertips",
             "UpLeg", "Leg", "Foot", "ToeBase", "Toes")
    for side, guides in zip(("Left", "Right"), sides):
        result.update({side+name: np.array(value) for name, value in zip(parts, guides)})
    return result


class PlayerRig:
    def __init__(self, donor, gender):
        self.source = donor
        self.gender = gender
        self.nodes = donor.doc["nodes"]
        skin = donor.doc["skins"][0]
        self.ids = skin["joints"]
        self.joint = {self.nodes[node]["name"]: index for index, node in enumerate(self.ids)}
        remap = {node: index for index, node in enumerate(self.ids)}
        self.children = [[remap[c] for c in self.nodes[node].get("children", []) if c in remap]
                         for node in self.ids]
        self.parent = np.full(len(self.ids), -1, int)
        for i, children in enumerate(self.children):
            self.parent[children] = i
        self.root = self.joint["Hips"]
        self.guides = joint_guides(gender)
        old_inverse = donor.array(skin["inverseBindMatrices"]).reshape(-1,4,4).transpose(0,2,1)
        old = np.linalg.inv(old_inverse).astype(float)
        self.rest = np.broadcast_to(np.eye(4), old.shape).copy()
        self.local = self.rest.copy()
        next_joint = {}
        for side in ("Left", "Right"):
            chains = (("Shoulder", "Arm", "ForeArm", "Hand", "Fingertips"),
                      ("UpLeg", "Leg", "Foot", "ToeBase", "Toes"))
            for chain in chains:
                next_joint.update({side+a: side+b for a,b in zip(chain, chain[1:])})
        next_joint.update({"Spine": "Spine1", "Spine1": "Spine2", "Spine2": "Neck", "Neck": "Head"})

        def place(i):
            name = self.nodes[self.ids[i]]["name"]
            parent = self.parent[i]
            old_pos = old[i,:3,3]
            orientation = old[i,:3,:3]
            if name in self.guides:
                coord = self.guides[name]
                if name in next_joint:
                    step = next_joint[name]
                    if step in self.joint:
                        before = old[self.joint[step],:3,3]-old_pos
                    else:
                        before = orientation[:,1]
                        if step.endswith("Toes"):
                            before = np.array((0,0,1))
                    orientation = aligned(before, self.guides[step]-coord) @ orientation
            else:
                delta = np.linalg.solve(old[parent,:3,:3], old_pos-old[parent,:3,3])
                coord = self.rest[parent,:3,3] + self.rest[parent,:3,:3] @ (delta*.68)
                orientation = self.rest[parent,:3,:3] @ np.linalg.solve(old[parent,:3,:3], orientation)
            u, _, vt = np.linalg.svd(orientation)
            self.rest[i,:3,:3] = u @ vt
            self.rest[i,:3,3] = coord
            self.local[i] = self.rest[i] if parent < 0 else np.linalg.solve(self.rest[parent],self.rest[i])
            for child in self.children[i]:
                place(child)
        place(self.root)
        self.inverse = np.linalg.inv(self.rest)

    def pack(self, target, mesh_nodes):
        doc = target.doc
        base = len(doc["nodes"])
        for i, joint in enumerate(self.ids):
            node = {"name": self.nodes[joint]["name"],
                    "rotation": quaternion(self.local[i,:3,:3]).tolist(),
                    "translation": self.local[i,:3,3].tolist()}
            if self.children[i]:
                node["children"] = [base+c for c in self.children[i]]
            doc["nodes"].append(node)
        doc["nodes"][0]["children"].append(base+self.root)
        for i in mesh_nodes:
            doc["nodes"][i]["skin"] = 0
        matrices = self.inverse.transpose(0,2,1).reshape(-1,16)
        doc["skins"] = [{"name": "Enlil player rig", "joints": list(range(base,base+len(self.ids))),
                         "skeleton": base+self.root,
                         "inverseBindMatrices": target.append(matrices, 5126, "MAT4")}]
        return base


def body_colors(model, primitive):
    uv = model.array(primitive["attributes"]["TEXCOORD_0"])
    material = model.doc["materials"][primitive["material"]]
    texture = material["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    image = model.doc["images"][model.doc["textures"][texture]["source"]]
    with Image.open(io.BytesIO(model.view(image["bufferView"]))) as decoded:
        rgb = np.asarray(decoded.convert("RGB"))
    pixel = np.clip(np.floor(uv * (rgb.shape[1],rgb.shape[0])).astype(int),
                    (0,0), (rgb.shape[1]-1,rgb.shape[0]-1))
    return rgb[pixel[:,1],pixel[:,0]].astype(float)


def smooth_body_weights(xyz, faces, field, anchors):
    # UV seams duplicate vertices in glTF. Use one weight field per position.
    _, welded = np.unique(np.rint(xyz*100000).astype(np.int32), axis=0, return_inverse=True)
    count = np.bincount(welded)
    groups = len(count)
    merged = np.zeros((groups, field.shape[1]), np.float32)
    np.add.at(merged, welded, field)
    merged /= count[:,None]
    pinned = np.zeros(groups, np.float32)
    np.maximum.at(pinned,welded,anchors)
    initial = merged.copy()
    triangles = welded[faces]
    edges = np.concatenate((triangles[:,[0,1]],triangles[:,[1,2]],triangles[:,[2,0]]))
    edges = np.unique(np.sort(edges,axis=1),axis=0)
    a, b = edges[edges[:,0]!=edges[:,1]].T
    degree = np.bincount(np.concatenate((a,b)),minlength=groups)
    for _ in range(24):
        neighbor = np.zeros_like(merged)
        np.add.at(neighbor,a,merged[b])
        np.add.at(neighbor,b,merged[a])
        use = degree>0
        relaxed = .40*merged[use]+.60*neighbor[use]/degree[use,None]
        merged[use] = initial[use]*pinned[use,None]+relaxed*(1.-pinned[use,None])
    return merged[welded]


def skin_weights(rig, xyz, name, rgb, faces):
    x, y, z = xyz.T
    field = np.zeros((len(xyz),len(rig.ids)),np.float32)
    def add(joint, values):
        field[:,rig.joint[joint]] += values
    if name in ("Sculpted head", "Ears", "Golden Hair"):
        add("Head", 1.)
    elif name == "Neck":
        above = ease(.589,.698,y)
        below = 1.-ease(.543,.604,y)
        add("Head", above)
        add("Neck", 1.-above-below)
        add("Spine2", below)
    elif name in ("LeftHand","RightHand"):
        wrist = rig.guides[name]
        side = name.removesuffix("Hand")
        elbow = rig.guides[side+"ForeArm"]
        palm = 1.-ease(wrist[1]-.034,wrist[1]+.042,y)
        upper = ease(elbow[1]-.080,elbow[1]+.076,y)
        add(name,palm)
        add(side+"ForeArm",1.-palm-upper)
        add(side+"Arm",upper)
    elif rgb is None:
        add("Spine2", 1.)
    else:
        red, green, blue = rgb.T
        side_coord = abs(x-rig.guides["Hips"][0])
        dark = 1.-ease(52.,127.,red)
        neutral = 1.-ease(11.,44.,red-blue)
        cape_end = -.35 if rig.gender=="female" else -.14
        cape = dark*neutral*(1.-ease(-.093,.023,z))*ease(cape_end-.025,cape_end+.055,y)
        arms = {}
        hand_anchor = np.zeros(len(xyz))
        pouch_anchor = np.zeros(len(xyz))
        for side, sign in (("Left",1.),("Right",-1.)):
            shoulder, elbow, wrist, fingers = (rig.guides[side+n] for n in
                                                 ("Arm","ForeArm","Hand","Fingertips"))
            anchors = np.stack((fingers,wrist,elbow,shoulder))
            cx = np.interp(y,anchors[:,1],anchors[:,0])
            cz = np.interp(y,anchors[:,1],anchors[:,2])
            edge = np.interp(y,(-.16,-.035,.13,.28,.49,.54),(.045,.047,.049,.059,.063,.050))
            outer = 1.-ease(edge-.021,edge+.017,(cx-x)*sign)
            shoulder_limit = 1.-ease(.425,.526,y)
            finger_limit = ease(fingers[1]-.038,fingers[1]-.009,y)
            # Geometry separates skin and linen from the dark cape behind the sleeves.
            depth = ease(cz-.107,cz-.068,z)*(1.-ease(cz+.089,cz+.147,z))
            inward = (cx-x)*sign
            contact_height = ease(-.26,-.18,y)*(1.-ease(.065,.164,y))
            leather = (1.-ease(83.,133.,green))*ease(10.,43.,red-blue)
            pouch = contact_height*leather*(
                .25+.75*np.maximum(ease(-.014,.031,inward),ease(.009,.064,z-cz)))
            skin = ease(98.,151.,green)*ease(130.,169.,red)
            palm = (1.-ease(.042,.081,abs(x-cx)))*(1.-ease(.057,.111,abs(z-cz)))
            palm *= contact_height*finger_limit*skin*(1.-cape)
            # Strong samples stay pinned during smoothing, so the weight field of
            # the pouch does not propagate into the palm or travel with the wrist.
            pouch *= ease(.118,.195,sign*x)*(1.-ease(.315,.389,sign*x))
            hand_anchor = np.maximum(hand_anchor,palm)
            pouch_anchor = np.maximum(pouch_anchor,pouch)
            arm = outer*shoulder_limit*finger_limit*depth*(1.-cape)
            arm = np.maximum(arm,palm)*(1.-ease(.13,.64,pouch))
            waist_cloth = contact_height*(1.-ease(55.,114.,green))*(1.-ease(.044,.114,y))
            arm *= 1.-ease(.15,.80,waist_cloth)
            arms[side] = arm
            upper = ease(elbow[1]-.080,elbow[1]+.076,y)
            hand = 1.-ease(wrist[1]-.045,wrist[1]+.047,y)
            add(side+"Arm", arm*upper)
            add(side+"ForeArm", arm*(1.-upper-hand))
            add(side+"Hand", arm*hand)
        remaining = 1.-arms["Left"]-arms["Right"]
        # Side accessories and the lower back cape ride on the pelvis.
        rust = ease(13.,42.,red-blue)*(1.-ease(125.,171.,green))
        blade = (ease(.253,.314,side_coord)*(1.-ease(-.042,.027,z))
                 *ease(-.675,-.617,y)*(1.-ease(.07,.20,y)))
        accessory = np.maximum(cape*(1.-ease(.32,.57,y)),ease(.14,.66,pouch_anchor))
        if rig.gender=="male":
            accessory = np.maximum(accessory,rust*blade)
        leg = remaining*(1.-ease(-.219,.029,y))*(1.-accessory)
        left = ease(-.045,.045,x-rig.guides["Hips"][0])
        for side, share in (("Left",left),("Right",1.-left)):
            knee = rig.guides[side+"Leg"][1]
            ankle = rig.guides[side+"Foot"][1]
            toe = rig.guides[side+"ToeBase"]
            thigh = ease(knee-.098,knee+.101,y)
            boot = 1.-ease(ankle-.060,ankle+.073,y)
            tip = boot*ease(toe[2]-.017,toe[2]+.058,z)
            add(side+"UpLeg", leg*share*thigh)
            add(side+"Leg", leg*share*(1.-thigh-boot))
            add(side+"Foot", leg*share*(boot-tip))
            add(side+"ToeBase", leg*share*tip)
        torso = remaining-leg
        lower = 1.-ease(.025,.205,y)
        shoulders = ease(.325,.488,y)
        middle = ease(.190,.326,y)
        add("Hips", torso*lower)
        add("Spine", torso*(1.-lower)*(1.-middle))
        add("Spine1", torso*(1.-lower)*middle*(1.-shoulders))
        add("Spine2", torso*(1.-lower)*middle*shoulders)
        anchors = np.maximum(ease(.32,.92,hand_anchor),ease(.24,.74,pouch_anchor))
        field = smooth_body_weights(xyz,faces,field,anchors)
    joint_ids = np.argsort(-field,axis=1,kind="stable")[:,:4]
    values = np.maximum(0.,np.take_along_axis(field,joint_ids,axis=1))
    values /= values.sum(axis=1,keepdims=True)
    assert np.all(np.isfinite(values)) and np.allclose(values.sum(1),1.)
    return joint_ids, values


def soften_rotation(rig, joint, clip, frames):
    name = rig.nodes[rig.ids[joint]]["name"]
    limb = name.removeprefix("Left").removeprefix("Right")
    factor = {
        "Arm": (.30,.52,.57), "ForeArm": (.34,.58,.65), "Hand": (.34,.58,.62),
        "Shoulder": (.54,.58,.63), "UpLeg": (.68,.75,.81), "Leg": (.89,.84,.92),
        "Foot": (.90,.88,.94), "ToeBase": (.88,.90,.94),
    }.get(limb)
    if factor is None or clip=="happy":
        return frames
    amount = factor[("idle","walk","run").index(clip)]
    rest = quaternion(rig.local[joint,:3,:3])
    aligned_frames = np.where((frames @ rest >= 0)[:,None],frames,-frames)
    blended = rest*(1.-amount)+aligned_frames*amount
    return blended/np.linalg.norm(blended,axis=1,keepdims=True)


def clear_running_wrists(rig, local, world, frames):
    """Keep the wrist path outside the belt equipment in the pelvis frame."""
    pelvis = world[:,rig.root]
    axes = pelvis[:,:3,:3]
    reference = {
        "male": (.391, .353),
        "female": (.382, .347),
    }[rig.gender]
    for side, sign, clearance in zip(("Left","Right"),(1.,-1.),reference):
        arm = rig.joint[side+"Arm"]
        hand = rig.joint[side+"Hand"]
        wrist = np.linalg.solve(axes,(world[:,hand,:3,3]-pelvis[:,:3,3])[...,None])[...,0]
        reach = np.linalg.solve(axes,(world[:,arm,:3,3]-world[:,hand,:3,3])[...,None])[...,0]
        shortfall = clearance - sign*wrist[:,0]
        move = .5*(shortfall+np.hypot(shortfall,.012))
        angle = sign*np.minimum(.30,np.arctan2(move,np.maximum(.16,reach[:,1])))
        zero = np.zeros_like(angle)
        swing = rotation(np.stack((zero,zero,np.sin(angle/2),np.cos(angle/2)),axis=1))
        parent_axes = world[:,rig.parent[arm],:3,:3]
        relative = np.linalg.solve(parent_axes,axes)
        local[:,arm,:3,:3] = relative @ swing @ np.linalg.inv(relative) @ local[:,arm,:3,:3]
        adjusted = np.stack([quaternion(m) for m in local[:,arm,:3,:3]])
        frames[arm] = np.where((adjusted*frames[arm]).sum(1,keepdims=True)<0.,-adjusted,adjusted)


def animate(target, rig, start, shoe_points, shoe_ids, shoe_weights, floor):
    clip_records = []
    running_skin = None
    for clip in rig.source.doc["animations"]:
        name = MOVES.get(clip["name"])
        if name is None:
            continue
        samplers = clip["samplers"]
        donor_tracks = { (c["target"]["node"],c["target"]["path"]): samplers[c["sampler"]]
                         for c in clip["channels"]}
        root_track = donor_tracks[(rig.ids[rig.root],"translation")]
        times = rig.source.array(root_track["input"])
        previous_hip = rig.source.array(root_track["output"])
        hip = np.repeat(rig.local[rig.root,:3,3][None,:],len(times),axis=0)
        hip[:,1] += (previous_hip[:,1] - previous_hip[:,1].mean())*.80
        world = np.zeros((len(times),len(rig.ids),4,4))
        local = np.broadcast_to(rig.local,world.shape).copy()
        local[:,rig.root,:3,3] = hip
        frames = {}
        for i, node in enumerate(rig.ids):
            track = donor_tracks.get((node,"rotation"))
            if track is not None:
                track_times = rig.source.array(track["input"])
                if not np.array_equal(track_times,times):
                    raise ValueError(f"Inconsistent sampling in {name}")
                value = soften_rotation(rig,i,name,rig.source.array(track["output"]).copy())
                if name in ("idle","walk","run"):
                    value[-1] = value[0] if np.dot(value[0],value[-1])>=0 else -value[0]
                frames[i] = value
                local[:,i,:3,:3] = rotation(value)

        def update(index):
            parent = rig.parent[index]
            world[:,index] = local[:,index] if parent < 0 else world[:,parent] @ local[:,index]
            for child in rig.children[index]:
                update(child)
        update(rig.root)
        if name=="run":
            clear_running_wrists(rig,local,world,frames)
            update(rig.root)
        skin = world @ rig.inverse[None]
        if name=="run":
            running_skin = skin
        # Keep the lowest weighted boot vertex above the same rest floor used by Godot.
        posed_floor = np.empty(len(times))
        for n, pose in enumerate(skin):
            vertex_y = np.einsum("nbi,ni->nb",pose[shoe_ids,1,:],shoe_points)
            posed_floor[n] = (vertex_y*shoe_weights).sum(1).min()
        lift = floor-posed_floor
        hip[:,1] += lift
        if name in ("idle","walk","run"):
            hip[-1] = hip[0]
        time_id = target.append(times,5126,"SCALAR",bounds=True)
        animation = {"name": name, "channels": [], "samplers": []}
        def channel(values, node, transform):
            kind = "VEC4" if transform=="rotation" else "VEC3"
            index = target.append(values,5126,kind)
            animation["channels"].append({"sampler": len(animation["samplers"]),
                                          "target": {"node": start+node, "path": transform}})
            animation["samplers"].append({"input": time_id,"output": index,"interpolation":"LINEAR"})
        channel(hip,rig.root,"translation")
        for index,value in frames.items():
            channel(value,index,"rotation")
        clip_records.append(animation)
        print(f"  {name}: {float(times[-1,0]):.2f}s, floor correction {lift.min():+.3f} to {lift.max():+.3f} m")
    target.doc["animations"] = clip_records
    return running_skin


def remove_waist_bridges(rig, xyz, faces, ids, weights, running_skin):
    """Remove fused surface slivers that would stretch between a hand and the belt."""
    local = np.zeros(len(faces), bool)
    center = xyz[faces].mean(axis=1)
    for side in ("Left","Right"):
        wrist = rig.guides[side+"Hand"]
        local |= ((abs(center[:,0]-wrist[0])<.125)
                  & (center[:,1]>-.206) & (center[:,1]<.101)
                  & (abs(center[:,2]-wrist[2])<.146))
    nearby = faces[local]
    used, indices = np.unique(nearby,return_inverse=True)
    indices = indices.reshape(-1,3)
    base = np.column_stack((xyz[used],np.ones(len(used))))
    order = np.array((1,2,0))
    original_edges = np.linalg.norm(xyz[nearby]-xyz[nearby[:,order]],axis=-1)
    stretch = np.zeros_like(original_edges)
    for pose in running_skin:
        moved = np.einsum("nbij,nj,nb->ni",pose[ids[used],:3,:],base,weights[used])
        edges = np.linalg.norm(moved[indices]-moved[indices[:,order]],axis=-1)
        stretch = np.maximum(stretch,edges)
    bridges = ((stretch-original_edges>.027)&(stretch>2.65*original_edges)).any(axis=1)
    dropped = np.zeros(len(faces), bool)
    dropped[local] = bridges
    for side in ("Left","Right"):
        wrist = rig.guides[side+"Hand"]
        elbow = rig.guides[side+"ForeArm"]
        hand_bones = [rig.joint[side+k] for k in ("Arm","ForeArm","Hand")]
        influence = (weights*np.isin(ids,hand_bones)).sum(1)[faces].mean(1)
        sample = np.clip((center[:,1]-wrist[1])/(elbow[1]-wrist[1]),0.,1)
        axis = wrist[None]+sample[:,None]*(elbow-wrist)[None]
        endpoint = ((center[:,1]<elbow[1]-.010)&(center[:,1]>wrist[1]-.148)
                    &(abs(center[:,0]-axis[:,0])<.103)&(abs(center[:,2]-axis[:,2])<.112))
        cutoff = np.where(center[:,1]<wrist[1]+.008,.24,.40)
        dropped |= endpoint&(influence>cutoff)
    print(f"  waist bridges and replaced palm triangles removed: {int(dropped.sum()):,}")
    return faces[~dropped]


def add_hand(model, rig, side, mat):
    """Build a continuous relaxed fist to replace the fused hand geometry."""
    wrist = rig.guides[side+"Hand"]
    elbow = rig.guides[side+"ForeArm"]
    tip = rig.guides[side+"Fingertips"]
    along = unit(tip-wrist)
    outside = np.array((1.,0.,0.)) if side=="Left" else np.array((-1.,0.,0.))
    lateral = unit(outside-np.dot(outside,along)*along)
    forward = np.cross(along,lateral)
    if forward[2]<0:
        forward = -forward
    # The forearm starts inside the sleeve and continues into the relaxed fist.
    size = 1.0 if rig.gender=="male" else .88
    fore = np.linalg.norm(elbow-wrist)
    profile = np.array([(-fore-.017,.043,.037,0.,0.),(-fore+.019,.044,.039,0.,0.),
                        (-fore*.67,.039,.035,0.,0.),(-fore*.33,.034,.030,0.,.001),
                        (-.024,.031,.028,0.,.001),(.004,.030,.027,0.,.001),
                        (.028,.035,.027,.001,.002),(.055,.039,.028,.002,.006),
                        (.076,.034,.027,-.001,.010),(.091,.025,.022,-.006,.013),
                        (.102,.013,.014,-.007,.012),(.109,.002,.003,-.007,.009)])
    profile[profile[:,0]>=0,0]*=size
    profile[:,1:]*=size
    rings, segments = 58, 48
    ts = np.linspace(profile[0,0],profile[-1,0],rings+1)
    a = np.linspace(-np.pi,np.pi,segments+1)
    span,depth,lean,curve = [np.interp(ts,profile[:,0],c)[:,None] for c in profile[:,1:].T]
    center = wrist + along*ts[:,None]
    # Follow the forearm axis for the small overlap above the wrist.
    center += np.minimum(ts,0.)[:,None]*(unit(wrist-elbow)-along)
    across = np.sin(a)[None,:]*span+lean
    knuckles = (np.cos(a*8)[None,:]*.0018
                *np.exp(-((ts[:,None]/size-.077)/.026)**2)*np.maximum(np.cos(a),0.))
    thumb = np.exp(-((ts[:,None]/size-.059)/.020)**2-((a[None,:]+.92)/.48)**2)
    across -= thumb*.009
    bulge = np.cos(a)[None,:]*depth+curve+knuckles+thumb*.008
    points = center[:,None,:]+across[...,None]*lateral+bulge[...,None]*forward
    uv = np.stack(np.meshgrid(np.linspace(0,1,segments+1),np.linspace(0,1,rings+1)),axis=-1)
    a0=(np.arange(rings)[:,None]*(segments+1)+np.arange(segments)).ravel()
    b=a0+segments+1
    faces=np.concatenate((np.stack((a0,b,b+1),1),np.stack((a0,b+1,a0+1),1)))
    end = rings*(segments+1)
    cap = np.array([(0,i+1,i) for i in range(1,segments-1)]+
                   [(end,end+i,end+i+1) for i in range(1,segments-1)])
    faces=np.concatenate((faces,cap))
    points=points.reshape(-1,3)
    v0,v1,v2=points[faces].transpose(1,0,2)
    raw=np.cross(v1-v0,v2-v0)
    if np.sum(raw*(points[faces].mean(1)-points.mean(0)))<0:
        faces=faces[:,::-1]
        raw=-raw
    normals=np.zeros_like(points)
    for column in faces.T:
        np.add.at(normals,column,raw)
    for index in range(0,len(points),segments+1):
        normals[index]+=normals[index+segments]
        normals[index+segments]=normals[index]
    normals /= np.maximum(np.linalg.norm(normals,axis=1,keepdims=True),1.e-12)
    prim = {"attributes": {
        "POSITION": model.append(points,5126,"VEC3",vertex=True,bounds=True),
        "NORMAL": model.append(normals,5126,"VEC3",vertex=True),
        "TEXCOORD_0": model.append(uv.reshape(-1,2),5126,"VEC2",vertex=True)},
        "indices": model.append(faces.ravel(),5123,"SCALAR",bounds=True), "material": mat}
    model.doc["bufferViews"][-1]["target"] = 34963
    model.doc["nodes"][0]["children"].append(len(model.doc["nodes"]))
    model.doc["nodes"].append({"name":side+"Hand","mesh":len(model.doc["meshes"])})
    model.doc["meshes"].append({"name":side+" hand surface","primitives":[prim]})


def hand_material(model, gender):
    """Paint soft color changes at the cuff, knuckles and thumb base."""
    y,a=np.mgrid[0:1:256j,-np.pi:np.pi:512j]
    base = np.array((219.,166.,131.) if gender=="male" else (226.,175.,145.))
    shade = .25 + .58*(1.-np.maximum(np.cos(a),0.))
    edge = np.exp(-((y-.87)/.079)**2)*.16
    fold = np.exp(-((a+.84)/.31)**2-((y-.82+.046*np.sin(a*3.))/.030)**2)*.31
    grain = (np.sin(a*11+2*y)*.09*np.exp(-((y-.92)/.042)**2)
             *np.maximum(np.cos(a),0.))
    color = base-(shade+edge+fold+grain)[...,None]*np.array((47.,56.,54.))
    buf = io.BytesIO()
    Image.fromarray(np.uint8(np.clip(color,0,255))).save(buf,format="PNG")
    blob = buf.getvalue()
    model.data.extend(b"\0" * (-len(model.data) % 4))
    view = {"buffer": 0,"byteOffset":len(model.data),"byteLength":len(blob)}
    desc = model.doc
    desc["images"].append({"bufferView":len(desc["bufferViews"]),"mimeType":"image/png","name":"Hand skin"})
    desc["bufferViews"].append(view)
    model.data.extend(blob)
    desc["textures"].append({"source":len(desc["images"])-1})
    desc["materials"].append({"name":"Hand skin","pbrMetallicRoughness":{
        "baseColorTexture":{"index":len(desc["textures"])-1},"metallicFactor":0.,"roughnessFactor":.91}})
    return len(desc["materials"])-1


def build(gender):
    painted = Glb(SOURCE / f"player_{gender}_cloud.glb")
    donor = Glb(ASSETS / f"player_{gender}_toon.glb")
    rig = PlayerRig(donor,gender)
    doc = painted.doc
    skin_mat = hand_material(painted,gender)
    for side in ("Left","Right"):
        add_hand(painted,rig,side,skin_mat)
    mesh_nodes = [i for i,n in enumerate(doc["nodes"]) if "mesh" in n]
    start = rig.pack(painted,mesh_nodes)
    for index in mesh_nodes:
        node = doc["nodes"][index]
        name = node["name"]
        for prim in doc["meshes"][node["mesh"]]["primitives"]:
            attrs = prim["attributes"]
            xyz = painted.array(attrs["POSITION"])
            is_body = index==mesh_nodes[0]
            rgb = body_colors(painted,prim) if is_body else None
            faces = painted.array(prim["indices"]).reshape(-1,3) if is_body else None
            ids, weights = skin_weights(rig,xyz,name,rgb,faces)
            attrs["JOINTS_0"] = painted.append(ids,5123,"VEC4",vertex=True)
            attrs["WEIGHTS_0"] = painted.append(weights,5126,"VEC4",vertex=True)
            if is_body:
                shoe = xyz[:,1]<-.78
                running_skin = animate(painted,rig,start,np.column_stack((xyz[shoe],np.ones(shoe.sum()))),
                                       ids[shoe],weights[shoe],xyz[:,1].min())
                cleaned = remove_waist_bridges(rig,xyz,faces,ids,weights,running_skin)
                component = 5123 if cleaned.max()<65536 else 5125
                prim["indices"] = painted.append(cleaned.ravel(),component,"SCALAR",bounds=True)
                painted.doc["bufferViews"][-1]["target"] = 34963
    if {a["name"] for a in doc["animations"]} != set(MOVES.values()):
        raise ValueError("The donor is missing an animation")
    doc["asset"]["generator"] = "Enlil painted player rig"
    return painted.encode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir",type=Path,default=ASSETS)
    args = parser.parse_args()
    result = {}
    for gender in ("male","female"):
        print(gender)
        result[gender] = build(gender)
    for gender,payload in result.items():
        path = args.output_dir / f"player_{gender}_gold.glb"
        path.write_bytes(payload)
        print(f"{path}: {len(payload):,} bytes")


if __name__ == "__main__":
    main()

"""Set Pose, the Blender add-on: pose one frame of a shipped clip and save it as a key that rebuild.py builds the clip
through. Run Blender with this file (blender -P addon.py, or Edit > Preferences > Add-ons > Install); the panel is in the
3D view's sidebar, tab "Set Pose":
  1 Load      imports the GLB at 30 fps and shows the chosen clip on the armature
  2 pose      go to the frame, turn bones (rotation only), do NOT key them: the pose is read as it stands
  3 Save key  writes the turned bones (more than 0.05 deg from the clip) as JSON {clip, frame, fps, glb, bones}
A key holds each bone's rotation as the glTF sampler stores it. Blender's bone axes differ from glTF's by a constant turn
per bone: Load measures it on the untouched clip (glTF world against Blender's pose, at the same frame)."""
import json
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix

sys.path.insert(0, str(Path(__file__).resolve().parent))
from core import Clip, Glb, angle_deg, mquat, rot  # noqa: E402

bl_info = {"name": "Set Pose", "blender": (4, 2, 0), "category": "Animation", "location": "3D view > Sidebar > Set Pose"}
Y_UP = Matrix(((1, 0, 0), (0, 0, 1), (0, -1, 0))).to_4x4()   # Blender's z up -> glTF's y up
TURNED_DEG = 0.05


def armature():
    return next((o for o in bpy.context.scene.objects if o.type == "ARMATURE"), None)


def gl_rot(arm, name):
    """a bone's world rotation in glTF axes, with Blender's own bone axes still in it"""
    return rot(np.array(Y_UP @ arm.matrix_world @ arm.pose.bones[name].matrix))


def load(glb, clip_name, fps=30):
    bpy.context.scene.render.fps = fps
    bpy.ops.import_scene.gltf(filepath=str(glb))
    arm = armature()
    action = next((a for a in bpy.data.actions if a.name == clip_name or a.name.startswith(clip_name + "_")), None)
    if arm is None or action is None:
        raise RuntimeError(f"no armature, or no clip {clip_name} (has {[a.name for a in bpy.data.actions]})")
    for track in arm.animation_data.nla_tracks:
        track.mute = True
    arm.animation_data.action = action
    if hasattr(arm.animation_data, "action_slot") and arm.animation_data.action_slot is None and action.slots:
        arm.animation_data.action_slot = action.slots[0]
    clip = Clip(Glb(glb), clip_name, fps)
    at = clip.first
    bpy.context.scene.frame_set(at)
    bpy.context.view_layer.update()
    w = clip.worlds(clip.over[at])
    axes = {b.name: (gl_rot(arm, b.name).T @ rot(w(b.name))).tolist() for b in arm.pose.bones if b.name in clip.node}
    # the same turn at another frame: a moved constant means the clip shown is not the clip read
    mid = clip.frames[len(clip.frames) // 2]
    bpy.context.scene.frame_set(mid)
    bpy.context.view_layer.update()
    w = clip.worlds(clip.over[mid])
    worst = max(angle_deg(mquat(gl_rot(arm, n) @ np.array(a)), mquat(rot(w(n)))) for n, a in axes.items())
    if worst > 0.5:
        raise RuntimeError(f"Blender's pose is {worst:.2f} deg off the GLB's clip at frame {mid}")
    arm["set_pose"] = json.dumps({"glb": str(glb), "clip": clip_name, "fps": fps, "axes": axes})
    return arm, worst


def locals_now(arm):
    """{bone: its rotation local to its parent, glTF's}, read from the pose as it stands"""
    state = json.loads(arm["set_pose"])
    clip = Clip(Glb(state["glb"]), state["clip"], state["fps"])
    world = {n: gl_rot(arm, n) @ np.array(a) for n, a in state["axes"].items()}
    out = {}
    for n in world:
        p = clip.g.parent.get(clip.node[n])
        while p is not None and clip.g.nodes[p].get("name") not in world:
            p = clip.g.parent.get(p)
        # a node above the bones (the armature object) never moves: its world turn is the clip's own
        parent = world[clip.g.nodes[p]["name"]] if p is not None else rot(clip.worlds({})(clip.g.nodes[clip.g.parent[clip.node[n]]]["name"]))
        out[n] = mquat(parent.T @ world[n])
    return clip, state, out


def save_key(arm, path):
    bpy.context.view_layer.update()
    clip, state, now = locals_now(arm)
    frame = bpy.context.scene.frame_current
    if frame not in clip.over:
        raise RuntimeError(f"frame {frame} is not in {clip.name} ({clip.first}..{clip.last})")
    was = clip.over[frame]
    bones = {n: [float(x) for x in q] for n, q in now.items()
             if clip.node[n] in was and "rotation" in was[clip.node[n]] and angle_deg(q, was[clip.node[n]]["rotation"]) > TURNED_DEG}
    if not bones:
        raise RuntimeError("no bone is turned: nothing to save")
    key = {"clip": state["clip"], "frame": frame, "fps": state["fps"], "glb": Path(state["glb"]).name, "bones": bones}
    Path(path).write_text(json.dumps(key, indent=1))
    return key


class SETPOSE_OT_load(bpy.types.Operator):
    bl_idname, bl_label = "setpose.load", "Load"

    def execute(self, context):
        s = context.scene
        try:
            load(bpy.path.abspath(s.setpose_glb), s.setpose_clip)
        except RuntimeError as e:
            self.report({"ERROR"}, str(e))
            return {"CANCELLED"}
        return {"FINISHED"}


class SETPOSE_OT_save(bpy.types.Operator):
    bl_idname, bl_label = "setpose.save", "Save key"

    def execute(self, context):
        try:
            key = save_key(armature(), bpy.path.abspath(context.scene.setpose_key))
        except (RuntimeError, KeyError, TypeError) as e:
            self.report({"ERROR"}, f"{e}")
            return {"CANCELLED"}
        self.report({"INFO"}, f"{len(key['bones'])} bones at frame {key['frame']}")
        return {"FINISHED"}


class SETPOSE_PT_panel(bpy.types.Panel):
    bl_label, bl_category, bl_space_type, bl_region_type = "Set Pose", "Set Pose", "VIEW_3D", "UI"

    def draw(self, context):
        for prop in ("setpose_glb", "setpose_clip"):
            self.layout.prop(context.scene, prop)
        self.layout.operator("setpose.load")
        self.layout.prop(context.scene, "setpose_key")
        self.layout.operator("setpose.save")


CLASSES = (SETPOSE_OT_load, SETPOSE_OT_save, SETPOSE_PT_panel)


def register():
    for c in CLASSES:
        bpy.utils.register_class(c)
    bpy.types.Scene.setpose_glb = bpy.props.StringProperty(name="GLB", subtype="FILE_PATH")
    bpy.types.Scene.setpose_clip = bpy.props.StringProperty(name="Clip", default="idle")
    bpy.types.Scene.setpose_key = bpy.props.StringProperty(name="Key", subtype="FILE_PATH", default="//key.json")


def unregister():
    for c in reversed(CLASSES):
        bpy.utils.unregister_class(c)


if __name__ == "__main__":
    register()

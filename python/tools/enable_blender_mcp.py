import addon_utils
import bpy

for mod_name in ("mcp_for_blender", "blender_mcp", "addon"):
    try:
        addon_utils.enable(mod_name, default_set=True, persistent=True)
    except Exception:
        pass

try:
    bpy.ops.wm.save_userpref()
except Exception:
    pass

for op_path in (("blendermcp", "start_server"), ("mcp_for_blender", "start_server")):
    try:
        ns = getattr(bpy.ops, op_path[0], None)
        if ns and hasattr(ns, op_path[1]):
            getattr(ns, op_path[1])()
            print(f"[OK] Started Blender MCP server via bpy.ops.{op_path[0]}.{op_path[1]}()")
            break
    except Exception as exc:
        print(f"[INFO] Blender MCP auto-start hook ({op_path}): {exc}")

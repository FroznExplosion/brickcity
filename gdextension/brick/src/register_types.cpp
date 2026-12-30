#include "register_types.h"
#include "brick_world.h"
#include "brick_terrain.h"
#include "terrain_biomes.h"
#include "brick_pools.h"
#include "brick_fluid.h"
#include "terrain_collapse.h"
#include "terrain_fit.h"
#include "world_preview.h"
#include "impostor_set.h"
#include "mesh_merge.h"
#include "shell_mesher.h"
#include "shaped_sampler.h"
#include "form_mesher.h"
#include "sdf_form.h"
#include "hull_flow.h"
#include "process_memory.h"
#include "ai/ai_nav.h"
#include "ai/ai_scheduler.h"
#include "ai/ai_world.h"
#include "ai/terrain_nav.h"
#include "creature/mesh_forge.h"
#include "swarm/flow_grid.h"
#include "swarm/lane_graph.h"
#include "swarm/swarm_core.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_brick_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    // The generator's main-thread hitch counters (TerrainGen2.md 19).
    brick::gen_mark_main_thread();
    ClassDB::register_class<BrickWorld>();
    ClassDB::register_class<BrickTerrain>();
    ClassDB::register_class<BrickWave>();
    // Pools: dug ground that fills from the sea (Water.md 12).
    ClassDB::register_class<BrickPools>();
    ClassDB::register_class<BrickFluid>();
    ClassDB::register_class<TerrainFit>();
    ClassDB::register_class<TerrainCollapse>();
    // The world menu's 3D view and the designer (Docs/WorldDesigner.md).
    ClassDB::register_class<WorldPreview>();
    // ImpostorLod's tiering and packing (scripts/render/impostor_lod.gd).
    ClassDB::register_class<ImpostorSet>();
    // RecipeMesh's merge (scripts/build/recipe_mesh.gd).
    ClassDB::register_class<MeshMerge>();
    // BuildingShell's arrays (scripts/city/building_shell.gd).
    ClassDB::register_class<ShellMesher>();
    // ShapedParts' cell sampling (scripts/build/shaped_parts.gd).
    ClassDB::register_class<ShapedSampler>();
    // The asset workshop's shells: a smooth surface round a sampled form.
    ClassDB::register_class<FormMesher>();
    // The asset workshop's SDF block-out (Docs/AssetWorkshop.md).
    ClassDB::register_class<SdfForm>();
    // Water inside a hull, its flow (Docs/Hulls.md 5, scripts/hulls/hull_water.gd).
    ClassDB::register_class<HullFlow>();
    // The metrics panel's RAM line (scripts/render/metrics_panel.gd).
    ClassDB::register_class<ProcessMemory>();
    // SwarmCore, from BoomerBorder (src/swarm/).
    ClassDB::register_class<SwarmCore>();
    ClassDB::register_class<LaneGraph>();
    ClassDB::register_class<FlowGrid>();
    // MeshForge, the procedural creatures' mesh builder (src/creature/).
    ClassDB::register_class<MeshForge>();
    // The AI's view of the city and its one budget (src/ai/, AIPlan P2).
    ClassDB::register_class<AIWorld>();
    ClassDB::register_class<AIScheduler>();
    ClassDB::register_class<AINav>();
    ClassDB::register_class<TerrainNav>();
}

void uninitialize_brick_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    BrickTerrain::release_caches();
}

extern "C" {
GDExtensionBool GDE_EXPORT brick_library_init(
        GDExtensionInterfaceGetProcAddress p_get_proc_address,
        const GDExtensionClassLibraryPtr p_library,
        GDExtensionInitialization *r_initialization) {
    godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);

    init_obj.register_initializer(initialize_brick_module);
    init_obj.register_terminator(uninitialize_brick_module);
    init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);

    return init_obj.init();
}
}

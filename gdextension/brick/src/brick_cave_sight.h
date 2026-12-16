#ifndef BRICK_CAVE_SIGHT_H
#define BRICK_CAVE_SIGHT_H

// CAVE SIGHT (Docs/TerrainVisibility.md 7): which deep sections the eye can
// see, through air, so the rest are not drawn.
//
// Every section is cut into 4 x 4 x 4 CELLS of 8 studs x 8 bricks x 8 studs
// (2.8 x 3.36 x 2.8 m). When a section is sampled, each cell records which of
// its six faces its air touches, and which PAIRS of faces one pocket of its
// air joins (15 bits, as Minecraft's cave culling keeps per 16^3 chunk).
// A line of sight runs through air only, and the cells it crosses step in at
// most three directions, never back (it is straight); inside each cell it
// goes from the face it came in by to the face it leaves by through air. So
// a search from the eye's cells that only crosses joined face pairs, never
// turns back on a direction it took, and keeps to the view cone reaches every
// cell any line of sight reaches -- and usually far fewer than the box holds.
//
// Conservative throughout: a section not sampled yet (or sampled for another
// world) is all air, a brick with any see-through plate (air, glass) is air,
// plates a section does not own (the surface tile's above it) are air, and
// the section beyond a face a search may cross is drawn even when its side is
// rock (that rock is what the eye sees).

#include "brick_terrain.h"

namespace brick {

/// After sample_section: the section's cells' face links, kept for the search.
void cave_sight_note(int tx, int sy, int tz, uint32_t field, const TileSample &s);
/// How many sections are kept; forget them all.
int cave_sight_count();
void cave_sight_clear();
/// The world changed (seed, generator, its edits cleared): every kept section
/// forgotten, and any noted later from a bake of the old world refused.
void cave_sight_world_changed();
/// sample_section alone (brick_terrain.cpp): notes the section's links.
bool section_sample_only(int tx, int sy, int tz);

}  // namespace brick

#endif

#pragma once
#include "notebook/core/worker/presentation.h"
#include "notebook/project.h"

namespace sputnik::notebook {
// Inert presentation only: never hydrate a VM, exports, inputs or source buffers.
struct SavedResults {
  worker::Presentation presentation;
  std::map<CellId, std::string> sources;
};
bool retains_results(const ProjectDocument &);
SavedResults read_saved_results(const std::filesystem::path &, const std::string &owner);
void clear_saved_results(const std::filesystem::path &);
bool save_results(const LoadedProject &, const Session &,
                  const std::map<CellId, std::uint64_t> &before);
}

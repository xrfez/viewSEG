#include "imgui_internal.h"

// The generated ImGuiIO layout differs from the bundled ImGui header.
// Read the context fields after ImGuiIO with the layout used by ImGui itself.
extern "C" ImGuiWindow** frameWindows(int* count, ImGuiWindow** moving) {
  ImGuiContext& context = *ImGui::GetCurrentContext();
  *count = context.Windows.Size;
  *moving = context.MovingWindow;
  return context.Windows.Data;
}

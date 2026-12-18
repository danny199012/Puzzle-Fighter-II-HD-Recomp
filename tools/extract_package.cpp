// extract_package - unpack an Xbox 360 content package (STFS "LIVE"/"PIRS"/
// "CON", or SVOD) into a folder, using the ReXGlue SDK's own container reader.
//
//   extract_package <package file> <output folder>
//
// For this game:
//   extract_package 2B9E5C72730ECC3C082910C1530336A288DAA4F458 \
//       ../2B9E5C72730ECC3C082910C1530336A288DAA4F458_extracted

#include <cstdio>
#include <filesystem>
#include <memory>
#include <queue>
#include <span>
#include <string>
#include <vector>

#include <rex/filesystem.h>
#include <rex/filesystem/devices/stfs_container_device.h>
#include <rex/filesystem/entry.h>
#include <rex/filesystem/file.h>

namespace fs = std::filesystem;
namespace rfs = rex::filesystem;
using rex::X_STATUS;

// Turns a container path into a relative host path, refusing anything that
// could land outside the output folder.
static bool SafeRelativePath(const std::string& entry_path, fs::path* out) {
  std::string p = entry_path;
  for (auto& c : p) {
    if (c == '\\') c = '/';
  }
  fs::path rel;
  for (const auto& part : fs::path(p)) {
    const auto s = part.generic_string();
    if (s.empty() || s == "/" || s == ".") continue;
    if (s == ".." || s.find(':') != std::string::npos) return false;
    rel /= part;
  }
  *out = rel;
  return true;
}

int main(int argc, char** argv) {
  if (argc != 3) {
    std::fprintf(stderr, "Usage: %s <package file> <output folder>\n", argv[0]);
    return 2;
  }
  const fs::path source = argv[1];
  const fs::path dest = argv[2];

  if (!fs::is_regular_file(source)) {
    std::fprintf(stderr, "Not a file: %s\n", source.string().c_str());
    return 1;
  }

  auto device = std::make_unique<rfs::StfsContainerDevice>("", source);
  if (!device->Initialize()) {
    std::fprintf(stderr,
                 "Could not open %s as an Xbox 360 content package "
                 "(see the log lines above).\n",
                 source.string().c_str());
    return 1;
  }

  std::error_code ec;
  fs::create_directories(dest, ec);
  if (ec) {
    std::fprintf(stderr, "Cannot create %s: %s\n", dest.string().c_str(),
                 ec.message().c_str());
    return 1;
  }

  std::queue<rfs::Entry*> queue;
  queue.push(device->ResolvePath("/"));
  if (!queue.front()) {
    std::fprintf(stderr, "Package has no root directory.\n");
    return 1;
  }

  std::vector<uint8_t> buffer(8u << 20);  // 8 MiB chunks
  size_t files = 0, failures = 0;
  uint64_t bytes = 0;

  while (!queue.empty()) {
    rfs::Entry* entry = queue.front();
    queue.pop();
    for (const auto& child : entry->children()) queue.push(child.get());

    fs::path rel;
    if (!SafeRelativePath(entry->path(), &rel)) {
      std::fprintf(stderr, "  skipping unsafe path: %s\n", entry->path().c_str());
      ++failures;
      continue;
    }
    const fs::path out_path = dest / rel;

    if (entry->attributes() & rfs::kFileAttributeDirectory) {
      fs::create_directories(out_path, ec);
      continue;
    }
    if (rel.empty()) continue;

    fs::create_directories(out_path.parent_path(), ec);

    rfs::File* in = nullptr;
    if (entry->Open(rfs::FileAccess::kFileReadData, &in) != X_STATUS_SUCCESS || !in) {
      std::fprintf(stderr, "  cannot open %s\n", entry->path().c_str());
      ++failures;
      continue;
    }

    std::FILE* out = std::fopen(out_path.string().c_str(), "wb");
    if (!out) {
      std::fprintf(stderr, "  cannot write %s\n", out_path.string().c_str());
      in->Destroy();
      ++failures;
      continue;
    }

    bool ok = true;
    const size_t total = entry->size();
    size_t offset = 0;
    while (offset < total) {
      const size_t want = std::min(buffer.size(), total - offset);
      size_t got = 0;
      if (in->ReadSync(std::span<uint8_t>(buffer.data(), want), offset, &got) !=
              X_STATUS_SUCCESS ||
          got == 0) {
        ok = false;
        break;
      }
      if (std::fwrite(buffer.data(), 1, got, out) != got) {
        ok = false;
        break;
      }
      offset += got;
    }
    std::fclose(out);
    in->Destroy();

    if (!ok) {
      std::fprintf(stderr, "  failed reading %s\n", entry->path().c_str());
      ++failures;
      continue;
    }
    std::printf("  %s (%zu bytes)\n", rel.generic_string().c_str(), total);
    ++files;
    bytes += total;
  }

  std::printf("Extracted %zu file(s), %llu bytes, to %s\n", files,
              static_cast<unsigned long long>(bytes), dest.string().c_str());
  if (!fs::exists(dest / "default.xex")) {
    std::printf("Note: no default.xex at the top level of the output.\n");
  }
  return failures ? 1 : 0;
}

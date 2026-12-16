//===- unittests/BuildSystem/BuildFileJSONTest.cpp ------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See http://swift.org/LICENSE.txt for license information
// See http://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

#include "llbuild/BuildSystem/BuildDescription.h"
#include "llbuild/BuildSystem/ShellCommand.h"

#include "StubBuildFileDelegate.h"
#include "TempDir.h"

#include "gtest/gtest.h"

#include <string>
#include <utility>
#include <vector>

using namespace llbuild;
using namespace llbuild::buildsystem;
using namespace llbuild::unittests;
using namespace llvm;

namespace {

/// Records each diagnostic's message, offset and length.
class RecordingDelegate : public StubBuildFileDelegate {
  const char* contents = nullptr;

public:
  std::vector<std::pair<std::string, long>> diagnostics;
  std::vector<unsigned> lengths;

  void setFileContentsBeingParsed(StringRef buffer) override {
    contents = buffer.data();
  }
  void error(StringRef filename, const BuildFileToken& at,
             const Twine& message) override {
    StubBuildFileDelegate::error(filename, at, message);
    diagnostics.emplace_back(message.str(),
                             at.start ? at.start - contents : -1);
    lengths.push_back(at.length);
  }
};

std::string shortDescriptionOf(const Command* command) {
  SmallString<64> result;
  command->getShortDescription(result);
  return result.str().str();
}

/// Prefixing a manifest with this sends it through llvm::yaml.
const char* yamlMarker = "---\n";

/// A surrogate pair escape decodes to one character, unlike in llvm::yaml.
TEST(BuildFileJSONTest, surrogatePairEscapes) {
  StubBuildFileDelegate delegate;
  TmpDir tempDir(__FUNCTION__);
  auto description = loadBuildFile(delegate, tempDir, R"({
  "client": {"name": "basic"},
  "commands": {
    "C": {"tool": "shell", "description": "é 😀", "args": ["/bin/true"]}
  }
})");

  ASSERT_TRUE(description != nullptr);
  EXPECT_TRUE(delegate.errors.empty());
  auto* command = commandNamed(*description, "C");
  ASSERT_TRUE(command != nullptr);
  EXPECT_EQ(shortDescriptionOf(command), "\xC3\xA9 \xF0\x9F\x98\x80");
}

/// Both front-ends build the same description from the same manifest.
TEST(BuildFileJSONTest, sameDescriptionAsYAML) {
  std::string manifest = R"({
  "client": {"name": "basic", "version": 3},
  "targets": {"all": ["<all>"], "other": ["out1"]},
  "default": "all",
  "nodes": {"/tmp/dir/": {"is-directory": "true"}},
  "env-bases": {"common": {"PATH": "/usr/bin", "LANG": "C"}},
  "commands": {
    "<all>": {"tool": "shell", "inputs": ["out0", "out1"],
              "outputs": ["<all>"], "args": ["/bin/true"]},
    "C0": {"tool": "shell", "description": "Compile \"a b\"",
           "inputs": ["in0", "/tmp/dir/"], "outputs": ["out0"],
           "args": ["/bin/sh", "-c", "echo 'x: y' \\\\ \t done"],
           "env-base": "common", "env": {"PATH": "/bin", "N": "0"},
           "deps": ["out0.d"], "deps-style": "makefile",
           "signature-ignored-args": [1], "allow-missing-inputs": true},
    "C1": {"tool": "shell", "inputs": [], "outputs": ["out1"],
           "args": "/bin/echo one", "inherit-env": false,
           "working-directory": "/tmp", "control-enabled": false}
  }
})";

  StubBuildFileDelegate jsonDelegate, yamlDelegate;
  TmpDir jsonDir(__FUNCTION__), yamlDir(__FUNCTION__);
  auto json = loadBuildFile(jsonDelegate, jsonDir, manifest);
  auto yaml = loadBuildFile(yamlDelegate, yamlDir, yamlMarker + manifest);
  ASSERT_TRUE(json != nullptr);
  ASSERT_TRUE(yaml != nullptr);
  EXPECT_EQ(jsonDelegate.errors, yamlDelegate.errors);

  EXPECT_EQ(json->getCommands().size(), 3u);
  ASSERT_EQ(json->getCommands().size(), yaml->getCommands().size());
  for (const auto& entry : yaml->getCommands()) {
    auto* other = commandNamed(*json, entry.getKey());
    ASSERT_TRUE(other != nullptr) << entry.getKey().str();
    EXPECT_EQ(other->getSignature(), entry.getValue()->getSignature())
        << entry.getKey().str();
    EXPECT_EQ(shortDescriptionOf(other),
              shortDescriptionOf(entry.getValue().get()));
  }
  EXPECT_EQ(json->getTargets().size(), yaml->getTargets().size());
  EXPECT_EQ(json->getDefaultTarget(), yaml->getDefaultTarget());
  EXPECT_EQ(json->getNodes().size(), yaml->getNodes().size());
  EXPECT_EQ(json->getEnvironmentBases().size(),
            yaml->getEnvironmentBases().size());
}

/// Both front-ends report the same problems at the same places.
TEST(BuildFileJSONTest, sameDiagnosticsAsYAML) {
  std::string base =
      R"({"client": {"name": "basic"}, "env-bases": {"b1": {"A": "1"}}, )"
      R"("commands": {COMMANDS}})";
  std::vector<std::string> commands = {
      // Duplicate command.
      R"("C": {"tool": "shell", "args": ["x"]}, "C": {"tool": "shell"})",
      // Unknown tool.
      R"("C": {"tool": "no-such-tool"})",
      // Tool is not first.
      R"("C": {"args": ["x"], "tool": "shell"})",
      // Missing tool.
      R"("C": {})",
      // Inputs not a list.
      R"("C": {"tool": "shell", "inputs": "x"})",
      // Outputs not a list.
      R"("C": {"tool": "shell", "outputs": {"a": "b"}})",
      // Nested list.
      R"("C": {"tool": "shell", "args": [["nested"], "x"]})",
      // Map value not a scalar.
      R"("C": {"tool": "shell", "env": {"A": ["1"]}})",
      // Unknown base.
      R"("C": {"tool": "shell", "env-base": "zz"})",
      // Command not a map.
      R"("C": [])",
      // Description not a scalar.
      R"("C": {"tool": "shell"}, )"
      R"("D": {"tool": "shell", "description": ["x"]})",
      // Malformed (missing comma).
      R"("C": {"tool": "shell" "args": ["x"]})",
  };
  for (const auto& command : commands) {
    std::string manifest = base;
    manifest.replace(manifest.find("COMMANDS"), 8, command);

    RecordingDelegate jsonDelegate, yamlDelegate;
    TmpDir jsonDir(__FUNCTION__), yamlDir(__FUNCTION__);
    loadBuildFile(jsonDelegate, jsonDir, manifest);
    loadBuildFile(yamlDelegate, yamlDir, yamlMarker + manifest);

    EXPECT_FALSE(jsonDelegate.diagnostics.empty()) << command;
    ASSERT_EQ(jsonDelegate.diagnostics.size(), yamlDelegate.diagnostics.size())
        << command;
    for (size_t i = 0; i != jsonDelegate.diagnostics.size(); ++i) {
      EXPECT_EQ(jsonDelegate.diagnostics[i].first,
                yamlDelegate.diagnostics[i].first)
          << command;
      EXPECT_EQ(jsonDelegate.diagnostics[i].second + long(strlen(yamlMarker)),
                yamlDelegate.diagnostics[i].second)
          << command;
      EXPECT_EQ(jsonDelegate.lengths[i], yamlDelegate.lengths[i]) << command;
    }
  }
}

} // namespace

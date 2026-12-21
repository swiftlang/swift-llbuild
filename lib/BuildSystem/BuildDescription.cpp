//===-- BuildDescription.cpp ----------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2019 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See http://swift.org/LICENSE.txt for license information
// See http://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

#include "llbuild/BuildSystem/BuildDescription.h"

#include "llbuild/BuildSystem/BuildValue.h"
#include "llbuild/BuildSystem/Command.h"
#include "llbuild/BuildSystem/Tool.h"

#include <thread>

using namespace llbuild;
using namespace llbuild::buildsystem;

Node::~Node() {}

Command::~Command() {}

basic::CommandSignature Command::getSignature() const {
  return basic::CommandSignature().combine(name);
}

BuildValue Command::getResultForOutputFromData(Node* node,
                                               const core::ValueType& value) {
  return getResultForOutput(node, BuildValue::fromData(value));
}


Tool::~Tool() {}

std::unique_ptr<Command> Tool::createCustomCommand(const BuildKey& key) {
  return nullptr;
}

Node& BuildDescription::addNode(std::unique_ptr<Node> value) {
  auto& result = *value.get();
  getNodes()[value->getName()] = std::move(value);
  return result;
}

Target& BuildDescription::addTarget(std::unique_ptr<Target> value) {
  auto& result = *value.get();
  getTargets()[value->getName()] = std::move(value);
  return result;
}

Command& BuildDescription::addCommand(std::unique_ptr<Command> value) {
  auto& result = *value.get();
  getCommands()[value->getName()] = std::move(value);
  return result;
}

Tool& BuildDescription::addTool(std::unique_ptr<Tool> value) {
  auto& result = *value.get();
  getTools()[value->getName()] = std::move(value);
  return result;
}

void llbuild::buildsystem::precomputeCommandSignatures(
    const BuildDescription& description, unsigned threadCount,
    const std::atomic<bool>& stop) {
  std::vector<const Command*> commands;
  for (const auto& entry : description.getCommands())
    if (entry.getValue()->signatureDependsOnlyOnDescription())
      commands.push_back(entry.getValue().get());

  std::atomic<size_t> next{0};
  auto work = [&] {
    while (!stop) {
      size_t i = next++;
      if (i >= commands.size())
        return;
      (void)commands[i]->getSignature();
    }
  };
  std::vector<std::thread> threads;
  for (unsigned i = 1; i < threadCount; ++i)
    threads.emplace_back(work);
  work();
  for (auto& thread : threads)
    thread.join();
}

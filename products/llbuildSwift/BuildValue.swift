// This source file is part of the Swift.org open source project
//
// Copyright 2019 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See http://swift.org/LICENSE.txt for license information
// See http://swift.org/CONTRIBUTORS.txt for Swift project authors

// This file contains Swift bindings for the llbuild C API.

#if canImport(Darwin)
import Darwin.C
#elseif os(Windows)
import ucrt
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Bionic)
import Bionic
#else
#error("Missing libc or equivalent")
#endif

import struct Foundation.Date

// We don't need this import if we're building
// this file as part of the llbuild framework.
#if !LLBUILD_FRAMEWORK
import llbuild
#endif

extension BuildValueKind: CustomStringConvertible {
    public var description: String {
        switch self {
        case .invalid: return "invalid"
        case .virtualInput: return "virtualInput"
        case .existingInput: return "existingInput"
        case .missingInput: return "missingInput"
        case .directoryContents: return "directoryContents"
        case .directoryTreeSignature: return "directoryTreeSignature"
        case .directoryTreeStructureSignature: return "directoryTreeStructureSignature"
        case .staleFileRemoval: return "staleFileRemoval"
        case .missingOutput: return "missingOutput"
        case .failedInput: return "failedInput"
        case .successfulCommand: return "successfulCommand"
        case .failedCommand: return "failedCommand"
        case .propagatedFailureCommand: return "propagatedFailureCommand"
        case .cancelledCommand: return "cancelledCommand"
        case .skippedCommand: return "skippedCommand"
        case .target: return "target"
        case .filteredDirectoryContents: return "filteredDirectoryContents"
        case .successfulCommandWithOutputSignature: return "successfulCommandWithOutputSignature"
        case .successfulCommandWithPayload: return "successfulCommandWithPayload"
        @unknown default:
            return "unknown"
        }
    }
}

extension BuildValueFileInfo: Equatable {
    public static func == (lhs: BuildValueFileInfo, rhs: BuildValueFileInfo) -> Bool {
        return lhs.device == rhs.device && lhs.inode == rhs.inode && lhs.mode == rhs.mode && lhs.size == rhs.size && lhs.modTime == rhs.modTime
    }
}

extension BuildValueFileInfo: CustomStringConvertible {
    public var description: String {
        return "<FileInfo device=\(device) inode=\(inode) mode=\(mode) size=\(size) modTime=\(modTime)>"
    }
}

extension BuildValueFileTimestamp: Equatable {
    public static func == (lhs: llb_build_value_file_timestamp_t_, rhs: BuildValueFileTimestamp) -> Bool {
        return lhs.seconds == rhs.seconds && lhs.nanoseconds == rhs.nanoseconds
    }
}

extension BuildValueFileTimestamp: Comparable {
    public static func < (lhs: BuildValueFileTimestamp, rhs: BuildValueFileTimestamp) -> Bool {
        if lhs.seconds != rhs.seconds { return lhs.seconds < rhs.seconds }
        return lhs.nanoseconds < rhs.nanoseconds
    }
}

extension BuildValueFileTimestamp: CustomStringConvertible {
    public var description: String {
        return "<FileTimestamp seconds=\(seconds) nanoseconds=\(nanoseconds)>"
    }
}

public extension Date {
    init(_ ft: BuildValueFileTimestamp) {
        // Using reference date, instead of 1970, which offers a bit more nanosecond precision since it is a lower absolute number.
        self.init(timeIntervalSinceReferenceDate: Double(ft.seconds) - Date.timeIntervalBetween1970AndReferenceDate + (1.0e-9 * Double(ft.nanoseconds)))
    }
}

/// Abstract class of a build value, use subclasses
public class BuildValue: CustomStringConvertible, Equatable, Hashable {
    /// Build values can be of different kind - each has its own subclass
    public typealias Kind = BuildValueKind
    /// Describes information about a file or directory
    public typealias FileInfo = BuildValueFileInfo
    /// Is part of the file info by providing a timestamp for the modifiation time
    public typealias FileTimestamp = BuildValueFileTimestamp
    /// Is a calculated signature of general purpose used by some of the subclasses
    public typealias CommandSignature = BuildValueCommandSignature
    
    /// The opaque pointer to the internal C++ class
    fileprivate let internalBuildValue: OpaquePointer
    fileprivate var owned: Bool = true
    
    fileprivate init(_ internalBuildValue: OpaquePointer) {
        self.internalBuildValue = internalBuildValue
    }
    
    /// Tries to construct a BuildValue from the given data
    ///
    /// NOTE: If the data is malformed this code might assert.
    public static func construct(from value: Value) -> BuildValue? {
        var llbData = copiedDataFromBytes(value.data)
        defer {
            llb_data_destroy(&llbData)
        }
        
        return construct(from: llb_build_value_make(&llbData))
    }

    public static func construct(from buildValue: OpaquePointer) -> BuildValue? {
        let kind = llb_build_value_get_kind(buildValue)
        switch kind {
        case .invalid: return Invalid(buildValue)
        case .virtualInput: return VirtualInput(buildValue)
        case .existingInput: return ExistingInput(buildValue)
        case .missingInput: return MissingInput(buildValue)
        case .directoryContents: return DirectoryContents(buildValue)
        case .directoryTreeSignature: return DirectoryTreeSignature(buildValue)
        case .directoryTreeStructureSignature: return DirectoryTreeStructureSignature(buildValue)
        case .staleFileRemoval: return StaleFileRemoval(buildValue)
        case .missingOutput: return MissingOutput(buildValue)
        case .failedInput: return FailedInput(buildValue)
        case .successfulCommand: return SuccessfulCommand(buildValue)
        case .failedCommand: return FailedCommand(buildValue)
        case .propagatedFailureCommand: return PropagatedFailureCommand(buildValue)
        case .cancelledCommand: return CancelledCommand(buildValue)
        case .skippedCommand: return SkippedCommand(buildValue)
        case .target: return Target(buildValue)
        case .filteredDirectoryContents: return FilteredDirectoryContents(buildValue)
        case .successfulCommandWithOutputSignature: return SuccessfulCommandWithOutputSignature(buildValue)
        case .successfulCommandWithPayload: return SuccessfulCommandWithPayload(buildValue)
        @unknown default: return nil
        }
    }
    
    deinit {
        // As implemented below, ownership of the internal build value may be
        // moved, thus we should only destroy it if we actually own it.
        if owned {
            llb_build_value_destroy(internalBuildValue)
        }
    }

    /// Moves ownership of the internal build value object
    /// This attempts to provide move semantics for uniquely owned instances to
    /// prevent copy overhead. If that cannot be guaranteed, it will clone the
    /// build value to ensure that the internal object remains valid for other
    /// references.
    static func move(_ value: inout BuildValue) -> OpaquePointer {
        if isKnownUniquelyReferenced(&value) {
            value.owned = false
            return value.internalBuildValue
        }

        return llb_build_value_clone(value.internalBuildValue)
    }
    
    static func clone(_ value: BuildValue) -> OpaquePointer {
        return llb_build_value_clone(value.internalBuildValue)
    }

    /// The kind of the build value.
    /// The kind also defines the subclass, so kind == .invalid means the instance should be of type Invalid
    public var kind: Kind {
        return llb_build_value_get_kind(internalBuildValue)
    }
    
    /// The raw value data
    public var valueData: ValueType {
        var result = ValueType()
        withUnsafeMutablePointer(to: &result) { ptr in
            llb_build_value_get_value_data(internalBuildValue, ptr) { context, data in
                context?.assumingMemoryBound(to: ValueType.self).pointee.append(data)
            }
        }
        return result
    }
    
    public var description: String {
        return "<BuildValue.\(type(of: self))>"
    }
    
    public static func ==(lhs: BuildValue, rhs: BuildValue) -> Bool {
        return lhs.equal(to: rhs)
    }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(valueData)
    }
    
    /// This needs to be overriden in subclass if properties need to be checked
    fileprivate func equal(to other: BuildValue) -> Bool {
        return type(of: self) == type(of: other)
    }
    
    /// An invalid value, for sentinel purposes.
    public final class Invalid: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_invalid())
        }
    }

    /// A value produced by a virtual input.
    public final class VirtualInput: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_virtual_input())
        }
    }

    /// A value produced by an existing input file.
    public final class ExistingInput: BuildValue {
        public convenience init(fileInfo: BuildValueFileInfo) {
            self.init(llb_build_value_make_existing_input(fileInfo))
        }
        
        /// Information about the existing input file
        public var fileInfo: FileInfo {
            return llb_build_value_get_output_info(internalBuildValue)
        }
        
        override func equal(to other: BuildValue) -> Bool {
            return (other as? ExistingInput)?.fileInfo == fileInfo
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) fileInfo=\(fileInfo)>"
        }
    }

    /// A value produced by a missing input file.
    public final class MissingInput: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_missing_input())
        }
    }

    /// The contents of a directory.
    public final class DirectoryContents: BuildValue {
        public convenience init(directoryInfo: FileInfo, contents: [String]) {
            let ptr = contents.withCArrayOfStrings { ptr in
                llb_build_value_make_directory_contents(directoryInfo, ptr, Int32(contents.count))
            }
            self.init(ptr)
        }
        
        /// The information about the directory
        public var fileInfo: FileInfo {
            return llb_build_value_get_output_info(internalBuildValue)
        }
        
        /// The contents of the directory
        public var contents: [String] {
            var result: [String] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_directory_contents(internalBuildValue, ptr) { ctx, data in
                    ctx!.assumingMemoryBound(to: [String].self).pointee.append(stringFromData(data))
                }
            }
            return result
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? DirectoryContents else { return false }
            return fileInfo == other.fileInfo && contents == other.contents
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) fileInfo=\(fileInfo) contents=[\(contents.joined(separator: ", "))]>"
        }
    }

    /// The signature of a directories contents.
    public final class DirectoryTreeSignature: BuildValue {
        public convenience init(signature: CommandSignature) {
            self.init(llb_build_value_make_directory_tree_signature(signature))
        }
        
        /// The signature of the directory tree
        public var signature: CommandSignature {
            return llb_build_value_get_directory_tree_signature(internalBuildValue)
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? DirectoryTreeSignature else { return false }
            return signature == other.signature
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) signature=\(signature)>"
        }
    }

    /// The signature of a directories structure.
    public final class DirectoryTreeStructureSignature: BuildValue {
        public convenience init(signature: CommandSignature) {
            self.init(llb_build_value_make_directory_tree_structure_signature(signature))
        }
        
        /// The signature of the directory's tree structure
        public var signature: CommandSignature {
            return llb_build_value_get_directory_tree_structure_signature(internalBuildValue)
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? DirectoryTreeStructureSignature else { return false }
            return signature == other.signature
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) signature=\(signature)>"
        }
    }

    /// A value produced by a command which succeeded, but whose output was
    /// missing.
    public final class MissingOutput: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_missing_output())
        }
    }

    /// A value for a produced output whose command failed or was cancelled.
    public final class FailedInput: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_failed_input())
        }
    }

    /// A value produced by a successful command.
    public final class SuccessfulCommand: BuildValue {
        public convenience init(outputInfos: [FileInfo]) {
            self.init(llb_build_value_make_successful_command(outputInfos, Int32(outputInfos.count)))
        }
        
        /// Information about the outputs of the command
        public var outputInfos: [FileInfo] {
            var result: [FileInfo] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_file_infos(internalBuildValue, ptr) { ctx, fileInfo in
                    ctx!.assumingMemoryBound(to: [FileInfo].self).pointee.append(fileInfo)
                }
            }
            return result
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? SuccessfulCommand else { return false }
            return outputInfos == other.outputInfos
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) outputInfos=[\(outputInfos.map { $0.description }.joined(separator: ", "))]>"
        }
    }

    /// A value produced by a failing command.
    public final class FailedCommand: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_failed_command())
        }
    }

    /// A value produced by a command which was skipped because one of its
    /// dependencies failed.
    public final class PropagatedFailureCommand: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_propagated_failure_command())
        }
    }

    /// A value produced by a command which was cancelled.
    public final class CancelledCommand: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_cancelled_command())
        }
    }

    /// A value produced by a command which was skipped.
    public final class SkippedCommand: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_skipped_command())
        }
    }

    /// Sentinel value representing the result of "building" a top-level target.
    public final class Target: BuildValue {
        public convenience init() {
            self.init(llb_build_value_make_target())
        }
    }

    /// A value produced by stale file removal.
    public final class StaleFileRemoval: BuildValue {
        public convenience init(fileList: [String]) {
            let ptr = fileList.withCArrayOfStrings { ptr in
                llb_build_value_make_stale_file_removal(ptr, Int32(fileList.count))
            }
            self.init(ptr)
        }
        
        /// A list of the files that got removed
        public var fileList: [String] {
            var result: [String] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_stale_file_list(internalBuildValue, ptr) { ctx, data in
                    ctx!.assumingMemoryBound(to: [String].self).pointee.append(stringFromData(data))
                }
            }
            return result
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? StaleFileRemoval else { return false }
            return fileList == other.fileList
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) fileList=[\(fileList.joined(separator: ", "))]>"
        }
    }

    /// The filtered contents of a directory.
    public final class FilteredDirectoryContents: BuildValue {
        public convenience init(contents: [String]) {
            let ptr = contents.withCArrayOfStrings { ptr in
                llb_build_value_make_filtered_directory_contents(ptr, Int32(contents.count))
            }
            self.init(ptr)
        }
        
        /// The contents of the directory with the filter applied
        public var contents: [String] {
            var result: [String] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_directory_contents(internalBuildValue, ptr) { ctx, data in
                    ctx!.assumingMemoryBound(to: [String].self).pointee.append(stringFromData(data))
                }
            }
            return result
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? FilteredDirectoryContents else { return false }
            return contents == other.contents
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) contents=[\(contents.joined(separator: ", "))]>"
        }
    }

    /// A value produced by a successful command with an output signature.
    public final class SuccessfulCommandWithOutputSignature: BuildValue {
        public convenience init(outputInfos: [FileInfo], signature: CommandSignature) {
            self.init(llb_build_value_make_successful_command_with_output_signature(outputInfos, Int32(outputInfos.count), signature))
        }
        
        /// Information about the outputs of the command
        public var outputInfos: [FileInfo] {
            var result: [FileInfo] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_file_infos(internalBuildValue, ptr) { ctx, fileInfo in
                    ctx!.assumingMemoryBound(to: [FileInfo].self).pointee.append(fileInfo)
                }
            }
            return result
        }
        
        /// The output signature of the command
        public var signature: CommandSignature {
            return llb_build_value_get_output_signature(internalBuildValue)
        }
        
        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? SuccessfulCommandWithOutputSignature else { return false }
            return outputInfos == other.outputInfos && signature == other.signature
        }
        
        public override var description: String {
            return "<BuildValue.\(type(of: self)) outputInfos=[\(outputInfos.map { $0.description }.joined(separator: ", "))] signature=\(signature)>"
        }
    }

    public final class SuccessfulCommandWithPayload: BuildValue {
        public convenience init(outputInfos: [FileInfo], payload: [UInt8]) {
            let value = payload.withUnsafeBufferPointer { buffer in
                llb_build_value_make_successful_command_with_payload(outputInfos, Int32(outputInfos.count), llb_data_t(length: UInt64(buffer.count), data: buffer.baseAddress))
            }
            self.init(value)
        }

        public var outputInfos: [FileInfo] {
            var result: [FileInfo] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_file_infos(internalBuildValue, ptr) { ctx, fileInfo in
                    ctx!.assumingMemoryBound(to: [FileInfo].self).pointee.append(fileInfo)
                }
            }
            return result
        }

        public var payload: [UInt8] {
            var result: [UInt8] = []
            withUnsafeMutablePointer(to: &result) { ptr in
                llb_build_value_get_payload(internalBuildValue, ptr) { ctx, data in
                    ctx!.assumingMemoryBound(to: [UInt8].self).pointee.append(contentsOf: UnsafeBufferPointer(start: data.data, count: Int(data.length)))
                }
            }
            return result
        }

        override func equal(to other: BuildValue) -> Bool {
            guard let other = other as? SuccessfulCommandWithPayload else { return false }
            return outputInfos == other.outputInfos && payload == other.payload
        }

        public override var description: String {
            return "<BuildValue.\(type(of: self)) outputInfos=[\(outputInfos.map { $0.description }.joined(separator: ", "))] payloadSize=\(payload.count)>"
        }
    }

}

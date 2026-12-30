//
//  CommandRunner.swift
//  airsync-mac
//
//  Fork: runs one command line tool and waits for it. The tool is a fixed path and every argument
//  is passed on its own, never through a shell. Blocks, so call it off the main thread.
//

import Foundation

nonisolated enum CommandRunner {
    struct Result: Equatable {
        let status: Int32
        /// What the tool printed, as far as `Capture` asked for it.
        let output: String

        var succeeded: Bool { status == 0 }
    }

    enum Capture {
        case nothing, standardOutput, outputAndErrors
    }

    /// - Parameter environment: nil keeps the app's own.
    /// - Throws: when the tool can't be started.
    static func run(
        _ tool: String,
        _ arguments: [String],
        capture: Capture = .nothing,
        environment: [String: String]? = nil
    ) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let pipe = Pipe()
        process.standardOutput = capture == .nothing ? FileHandle.nullDevice : pipe
        process.standardError = capture == .outputAndErrors ? pipe : FileHandle.nullDevice
        try process.run()
        // Read before waiting: a tool that fills the pipe would otherwise never finish.
        let data = capture == .nothing ? Data() : pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}

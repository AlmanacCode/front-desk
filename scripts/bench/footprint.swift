// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// Sample only Dev and the browser that launched its native messaging bridge.
// No process paths, arguments, URLs or window titles leave this process.
import Darwin
import Foundation

let installedChrome = CommandLine.arguments.contains("--installed-chrome")
let browserSuffix = installedChrome ? "/Google Chrome" : "/Google Chrome for Testing"

struct Usage {
    var bytes: UInt64 = 0
    var ticks: UInt64 = 0
}

func usage(_ pid: Int32) -> Usage? {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
        }
    }
    guard result == 0 else { return nil }
    return Usage(bytes: info.ri_phys_footprint, ticks: info.ri_user_time + info.ri_system_time)
}

func groups() throws -> (processes: [String: Set<Int32>], scripts: Set<Int32>) {
    let task = Process()
    let pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "pid=,ppid=,comm="]
    task.standardOutput = pipe
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    var dev = Set<Int32>()
    var scripts = Set<Int32>()
    var browsers = Set<Int32>()
    var children: [Int32: [Int32]] = [:]
    var chrome = Set<Int32>()
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
        let fields = line.split(separator: " ", maxSplits: 2)
        guard fields.count == 3, let pid = Int32(fields[0]), let parent = Int32(fields[1]) else { continue }
        let path = fields[2]
        if path.contains("/Front Desk Dev.app/") {
            dev.insert(pid)
            if path.hasSuffix("/computer-use-script") { scripts.insert(pid) }
            if path.hasSuffix("/front-desk-browser-bridge") { browsers.insert(parent) }
        } else {
            if path.hasSuffix(browserSuffix) { chrome.insert(pid) }
            children[parent, default: []].append(pid)
        }
    }
    browsers.formIntersection(chrome)
    var queue = Array(browsers)
    while let pid = queue.popLast() {
        for child in children[pid] ?? [] where browsers.insert(child).inserted { queue.append(child) }
    }
    return (["dev": dev, (installedChrome ? "googleChrome" : "chromeForTesting"): browsers], scripts)
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--pid" {
    guard let pid = Int32(CommandLine.arguments[2]), let sample = usage(pid) else { exit(1) }
    print(Double(sample.bytes) / 1_048_576)
    exit(0)
}

var previous: [Int32: Usage] = [:]
var last = mach_absolute_time()
while true {
    let (processes, scripts) = try groups()
    let now = mach_absolute_time()
    var current: [Int32: Usage] = [:]
    var output: [String: [String: Double]] = [:]
    for (name, pids) in processes {
        var bytes: UInt64 = 0
        var ticks: UInt64 = 0
        var count = 0
        for pid in pids {
            guard let value = usage(pid) else { continue }
            bytes += value.bytes
            count += 1
            current[pid] = value
            if let old = previous[pid], old.ticks <= value.ticks { ticks += value.ticks - old.ticks }
        }
        var sample = ["MiB": Double(bytes) / 1_048_576, "measured": Double(count), "found": Double(pids.count)]
        if name == "dev" {
            // Report the subset from the same sample without counting workers twice.
            let workers = scripts.compactMap { current[$0] }
            sample["scriptMiB"] = Double(workers.reduce(UInt64(0)) { $0 + $1.bytes }) / 1_048_576
            sample["scriptCount"] = Double(workers.count)
        }
        if !previous.isEmpty { sample["cpuPercent"] = 100 * Double(ticks) / Double(now - last) }
        output[name] = sample
    }
    previous = current
    last = now
    let json = try JSONEncoder().encode(output)
    print(String(decoding: json, as: UTF8.self))
    fflush(stdout)
    if CommandLine.arguments.contains("--once") { break }
    sleep(5)
}

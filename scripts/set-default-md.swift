#!/usr/bin/env swift
import Foundation
import CoreServices
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 3 else {
    fputs("usage: set-default-md.swift /path/to/MDLight.app com.francesco.MDLight\n", stderr)
    exit(64)
}

let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let bundleIdentifier = CommandLine.arguments[2]

LSRegisterURL(appURL as CFURL, true)

let extensions = ["md", "markdown", "mdown", "mkd"]
var identifiers = Set(["net.daringfireball.markdown", "public.markdown"])

for ext in extensions {
    if let identifier = UTType(filenameExtension: ext)?.identifier {
        identifiers.insert(identifier)
    }
}

var failed = false
for identifier in identifiers.sorted() {
    let status = LSSetDefaultRoleHandlerForContentType(identifier as CFString, .all, bundleIdentifier as CFString)
    if status == noErr {
        print("registered \(bundleIdentifier) for \(identifier)")
    } else {
        failed = true
        fputs("failed \(identifier): \(status)\n", stderr)
    }
}

exit(failed ? 1 : 0)

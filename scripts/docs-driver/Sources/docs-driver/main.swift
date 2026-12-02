import Foundation
import SourceKittenFramework

// Drop-in replacement for `sourcekitten doc --spm --module-name <name>` that documents the module in
// batches, each in its own short-lived worker process.
//
// sourcekitd keeps roughly 100 MB of state alive per documented file for the life of the process, so a
// single `sourcekitten doc --spm` run needs memory proportional to the number of source files and gets
// OOM-killed on GitHub-hosted runners once the module is big enough. Restarting the process every few
// files bounds the peak. The output is the same JSON array `sourcekitten doc` prints.

/// Separates one file's JSON from the next on a worker's stdout. Never appears in JSON output (it is a
/// control character, which JSON strings must escape).
let recordSeparator = "\u{1E}"

func fail(_ message: String) -> Never {
	FileHandle.standardError.write(Data("docs-driver: \(message)\n".utf8))
	exit(1)
}

func value(of flag: String, in args: [String]) -> String? {
	guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
	return args[index + 1]
}

// MARK: Worker

/// Documents the files named in `files` and writes each file's JSON, followed by a record separator, to stdout.
func runWorker(_ args: [String]) {
	guard let argsFile = value(of: "--compiler-args", in: args),
		let data = FileManager.default.contents(atPath: argsFile),
		let compilerArguments = try? JSONDecoder().decode([String].self, from: data),
		let offset = value(of: "--offset", in: args).flatMap({ Int($0) }),
		let total = value(of: "--total", in: args).flatMap({ Int($0) }),
		let separator = args.firstIndex(of: "--")
	else { fail("malformed worker arguments") }
	let files = Array(args[(separator + 1)...])
	for (index, path) in files.enumerated() {
		let name = (path as NSString).lastPathComponent
		guard let file = File(path: path) else {
			FileHandle.standardError.write(Data("Could not parse `\(name)`.\n".utf8))
			continue
		}
		FileHandle.standardError.write(Data("Parsing \(name) (\(offset + index + 1)/\(total))\n".utf8))
		if let docs = SwiftDocs(file: file, arguments: compilerArguments) {
			FileHandle.standardOutput.write(Data((docs.description + recordSeparator).utf8))
		}
	}
}

// MARK: Parent

func runParent(_ args: [String]) {
	guard let moduleName = value(of: "--module-name", in: args) else { fail("--module-name is required") }
	let batchSize = value(of: "--batch-size", in: args).flatMap { Int($0) } ?? 25
	guard batchSize > 0 else { fail("--batch-size must be positive") }

	// One build to learn the module's source files and compiler arguments, as `sourcekitten doc --spm` does.
	guard let module = Module(spmArguments: [], spmName: moduleName) else {
		fail("could not load module \(moduleName)")
	}
	let files = module.sourceFiles.sorted()
	let argsFile = FileManager.default.temporaryDirectory.appendingPathComponent("docs-driver-\(getpid()).json")
	do {
		try JSONEncoder().encode(module.compilerArguments).write(to: argsFile)
	} catch {
		fail("could not write compiler arguments: \(error)")
	}
	defer { try? FileManager.default.removeItem(at: argsFile) }

	let outputHandle: FileHandle
	if let outputPath = value(of: "--output", in: args) {
		FileManager.default.createFile(atPath: outputPath, contents: nil)
		guard let handle = FileHandle(forWritingAtPath: outputPath) else { fail("cannot write \(outputPath)") }
		outputHandle = handle
	} else {
		outputHandle = FileHandle.standardOutput
	}

	guard let executable = Bundle.main.executablePath else { fail("cannot locate own executable") }
	outputHandle.write(Data("[".utf8))
	var wroteAny = false
	for start in stride(from: 0, to: files.count, by: batchSize) {
		let batch = Array(files[start..<min(start + batchSize, files.count)])
		let worker = Process()
		worker.executableURL = URL(fileURLWithPath: executable)
		worker.arguments =
			[
				"--worker", "--compiler-args", argsFile.path, "--offset", String(start), "--total",
				String(files.count), "--",
			] + batch
		let pipe = Pipe()
		worker.standardOutput = pipe
		do { try worker.run() } catch { fail("could not start worker: \(error)") }
		// Read before waiting so a full pipe can't stall the worker.
		let output = pipe.fileHandleForReading.readDataToEndOfFile()
		worker.waitUntilExit()
		guard worker.terminationStatus == 0 else {
			fail("worker for files \(start + 1)-\(start + batch.count) exited with status \(worker.terminationStatus)")
		}
		let records = String(decoding: output, as: UTF8.self).components(separatedBy: recordSeparator)
			.filter { !$0.isEmpty }
		for record in records {
			// Match the `[a, b, c]` formatting Swift gives `print([SwiftDocs])`, which is what sourcekitten emits.
			outputHandle.write(Data((wroteAny ? ", " : "").utf8))
			outputHandle.write(Data(record.utf8))
			wroteAny = true
		}
	}
	outputHandle.write(Data("]\n".utf8))
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--worker") {
	runWorker(arguments)
} else {
	runParent(arguments)
}

// swift-tools-version:5.9
import PackageDescription

let package = Package(
	name: "docs-driver",
	platforms: [.macOS(.v13)],
	dependencies: [
		// Keep in step with the SourceKitten used by the Jazzy docs build (see scripts/generatedocs.sh).
		.package(url: "https://github.com/jpsim/SourceKitten.git", exact: "0.39.0")
	],
	targets: [
		.executableTarget(
			name: "docs-driver",
			dependencies: [.product(name: "SourceKittenFramework", package: "SourceKitten")]
		)
	]
)

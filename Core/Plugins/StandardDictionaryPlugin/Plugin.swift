import Foundation
import PackagePlugin

@main
struct StandardDictionaryPlugin: BuildToolPlugin {
    struct MissingConverter: Error {}

    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let converter = context.package.dependencies.first(where: {
            $0.package.displayName.lowercased() == "azookeykanakanjiconverter"
        }) else { throw MissingConverter() }
        let dictionary = converter.package.directoryURL
            .appending(path: "Sources/KanaKanjiConverterModuleWithDefaultDictionary/azooKey_dictionary_storage/Dictionary")
        let names = target.directoryURL.appending(path: "JapaneseNames")
        let terms = target.directoryURL.appending(path: "TechnicalTerms")
        let generator = context.package.directoryURL.appending(path: "Tools/build_standard_names.py")
        let output = context.pluginWorkDirectoryURL.appending(path: "StandardDictionary")
        let sources = ["姓", "名"].map { names.appending(path: "ことのは帳・日本人名・\($0).txt") }
        let termsFile = terms.appending(path: "control_terms.tsv")
        let reviewedDocuments = ["出典.md", "同梱時の変更.md"].map {
            names.appending(path: "出典とライセンス/\($0)")
        }
        return [.buildCommand(
            displayName: "Build and verify the standard dictionary",
            executable: URL(fileURLWithPath: "/usr/bin/python3"),
            arguments: ["-I", "-B", generator.path, "--terms", terms.path,
                        dictionary.path, names.path, output.path],
            // Track the whole copied resource directory so additions also rerun
            // the generator's allowlist check during incremental builds.
            inputFiles: [generator, dictionary, names, terms, termsFile, terms.appending(path: "compounds.tsv"),
                         context.package.directoryURL.appending(path: "Package.swift")]
                + sources + reviewedDocuments,
            outputFiles: [output]
        )]
    }
}

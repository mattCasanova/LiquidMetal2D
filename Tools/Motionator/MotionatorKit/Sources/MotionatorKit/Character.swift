//
//  Character.swift
//  MotionatorKit
//
//  Created by Matt Casanova on 10/6/26.
//

import Foundation
import LiquidMetal2D

/// One rig, its clips, its skins and its part images: the whole document, a value.
public struct Character: Equatable, Sendable {
    public var rig: SkeletonDefinition
    /// Unique names.
    public var clips: [AnimationClip]
    /// Unique names, at least one. The first is what a sheet draws unless asked otherwise.
    public var skins: [Skin]
    /// PNG bytes by name; a `SkinImage.textureName` names one of these.
    public var images: [String: Data]

    public init(rig: SkeletonDefinition, clips: [AnimationClip] = [], skins: [Skin], images: [String: Data] = [:]) {
        self.rig = rig
        self.clips = clips
        self.skins = skins
        self.images = images
    }

    public func clip(named name: String) -> AnimationClip? {
        clips.first { $0.name == name }
    }

    public func skin(named name: String) -> Skin? {
        skins.first { $0.name == name }
    }

    /// Every texture name any skin uses, sorted.
    public var textureNames: [String] {
        var names: Set<String> = []
        for skin in skins {
            for part in skin.parts.values {
                for image in part.images.values {
                    if let name = image.textureName { names.insert(name) }
                }
            }
        }
        return names.sorted()
    }

    /// Texture names the skins use that have no image. The renderer draws
    /// those parts white.
    public var missingImages: [String] {
        textureNames.filter { images[$0] == nil }
    }
}

public enum CharacterError: Error, CustomStringConvertible, Equatable {
    case notAFolder(String)
    case noRig(String)
    case severalRigs([String])
    case clipDoesNotFit(clip: String, reason: String)
    case duplicateClip(String)
    case noSkins
    case duplicateSkin(String)
    case skinDoesNotFit(skin: String, reason: String)

    public var description: String {
        switch self {
        case .notAFolder(let path): "\(path) is not a folder"
        case .noRig(let path): "no *\(CharacterFiles.rigSuffix) in \(path)"
        case .severalRigs(let names): "more than one rig: \(names.joined(separator: ", "))"
        case .clipDoesNotFit(let clip, let reason): "clip \(clip) does not fit the rig: \(reason)"
        case .duplicateClip(let name): "two clips named \(name)"
        case .noSkins: "a character needs at least one skin"
        case .duplicateSkin(let name): "two skins named \(name)"
        case .skinDoesNotFit(let skin, let reason): "skin \(skin) does not fit the rig: \(reason)"
        }
    }
}

/// A character on disk: a folder (`Hero.character/`) holding the files the
/// engine already reads, in the places the tool and the game agree on.
///
/// ```
/// Hero.character/
///   Hero.rig.json
///   clips/walk.clip.json
///   skins/default.skin.json
///   images/torso.png
/// ```
///
/// A version 1 rig (no `version`, `attachments` carrying the art) reads as a
/// version 2 rig plus a skin named `default`, so an old folder opens; saving
/// it writes the new shape.
public enum CharacterFiles {
    public static let packageExtension = "character"
    public static let rigSuffix = ".rig.json"
    public static let clipSuffix = ".clip.json"
    public static let skinSuffix = ".skin.json"
    public static let clipsFolder = "clips"
    public static let skinsFolder = "skins"
    public static let imagesFolder = "images"

    // MARK: - FileWrapper (the app's document and the CLI share this)

    public static func read(_ wrapper: FileWrapper, name: String = "") throws -> Character {
        guard wrapper.isDirectory, let entries = wrapper.fileWrappers else { throw CharacterError.notAFolder(name) }
        let rigNames = entries.keys.filter { $0.hasSuffix(rigSuffix) }.sorted()
        guard let rigName = rigNames.first else { throw CharacterError.noRig(name) }
        guard rigNames.count == 1 else { throw CharacterError.severalRigs(rigNames) }
        let (rig, migratedSkin) = try readRig(try data(of: entries[rigName], named: rigName))

        var clips: [AnimationClip] = []
        if let clipEntries = entries[clipsFolder]?.fileWrappers {
            for clipName in clipEntries.keys.sorted() where clipName.hasSuffix(clipSuffix) {
                clips.append(try AnimationFiles.clip(from: try data(of: clipEntries[clipName], named: clipName)))
            }
        }
        var skins: [Skin] = []
        if let skinEntries = entries[skinsFolder]?.fileWrappers {
            for skinName in skinEntries.keys.sorted() where skinName.hasSuffix(skinSuffix) {
                skins.append(try AnimationFiles.skin(from: try data(of: skinEntries[skinName], named: skinName)))
            }
        }
        if skins.isEmpty, let migratedSkin { skins = [migratedSkin] }
        var images: [String: Data] = [:]
        if let imageEntries = entries[imagesFolder]?.fileWrappers {
            for (fileName, entry) in imageEntries where fileName.lowercased().hasSuffix(".png") {
                images[String(fileName.dropLast(4))] = try data(of: entry, named: fileName)
            }
        }
        let character = Character(rig: rig, clips: clips, skins: skins, images: images)
        try validate(character)
        return character
    }

    /// `rigName` is the rig file's stem, usually the folder's.
    public static func wrapper(for character: Character, rigName: String) throws -> FileWrapper {
        try validate(character)
        var entries: [String: FileWrapper] = [:]
        entries[rigName + rigSuffix] = FileWrapper(regularFileWithContents: try AnimationFiles.data(for: character.rig))
        var clipEntries: [String: FileWrapper] = [:]
        for clip in character.clips {
            clipEntries[clip.name + clipSuffix] = FileWrapper(
                regularFileWithContents: try AnimationFiles.data(for: clip))
        }
        entries[clipsFolder] = FileWrapper(directoryWithFileWrappers: clipEntries)
        var skinEntries: [String: FileWrapper] = [:]
        for skin in character.skins {
            skinEntries[skin.name + skinSuffix] = FileWrapper(
                regularFileWithContents: try AnimationFiles.data(for: skin))
        }
        entries[skinsFolder] = FileWrapper(directoryWithFileWrappers: skinEntries)
        var imageEntries: [String: FileWrapper] = [:]
        for (name, data) in character.images {
            imageEntries[name + ".png"] = FileWrapper(regularFileWithContents: data)
        }
        entries[imagesFolder] = FileWrapper(directoryWithFileWrappers: imageEntries)
        return FileWrapper(directoryWithFileWrappers: entries)
    }

    // MARK: - URLs

    public static func load(at url: URL) throws -> Character {
        try read(try FileWrapper(url: url, options: .immediate), name: url.lastPathComponent)
    }

    /// Writes the whole folder. `rigName` defaults to the folder's stem.
    public static func save(_ character: Character, to url: URL, rigName: String? = nil) throws {
        let name = rigName ?? url.deletingPathExtension().lastPathComponent
        try wrapper(for: character, rigName: name).write(to: url, options: .atomic, originalContentsURL: nil)
    }

    /// A rig file with clips given by path, the skins beside the rig (or in a
    /// `skins/` folder), and images looked up by name next to the rig, in an
    /// `images/` folder beside it, or one folder up: the demo's `Animations/`
    /// folder works without a `.character`. A version 1 rig brings its own skin.
    public static func load(rigAt rigURL: URL, clips clipURLs: [URL]) throws -> Character {
        let (rig, migratedSkin) = try readRig(try Data(contentsOf: rigURL))
        let clips = try clipURLs.map { try AnimationFiles.loadClip(at: $0) }
        let folder = rigURL.deletingLastPathComponent()
        var skins = try skinURLs(besideRig: rigURL).map { try AnimationFiles.loadSkin(at: $0) }
        if skins.isEmpty, let migratedSkin { skins = [migratedSkin] }
        var images: [String: Data] = [:]
        let candidates = [folder, folder.appendingPathComponent(imagesFolder), folder.deletingLastPathComponent()]
        for name in Character(rig: rig, skins: skins).textureNames {
            for candidate in candidates {
                let file = candidate.appendingPathComponent(name + ".png")
                if let data = try? Data(contentsOf: file) {
                    images[name] = data
                    break
                }
            }
        }
        let character = Character(rig: rig, clips: clips, skins: skins, images: images)
        try validate(character)
        return character
    }

    /// Every clip in a folder beside `rigURL` (or in its `clips/` folder).
    public static func clipURLs(besideRig rigURL: URL) -> [URL] {
        files(withSuffix: clipSuffix, besideRig: rigURL, orIn: clipsFolder)
    }

    /// Every skin in a folder beside `rigURL` (or in its `skins/` folder).
    public static func skinURLs(besideRig rigURL: URL) -> [URL] {
        files(withSuffix: skinSuffix, besideRig: rigURL, orIn: skinsFolder)
    }

    private static func files(withSuffix suffix: String, besideRig rigURL: URL, orIn subfolder: String) -> [URL] {
        let folder = rigURL.deletingLastPathComponent()
        var urls: [URL] = []
        for candidate in [folder, folder.appendingPathComponent(subfolder)] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: candidate.path)) ?? []
            urls += names.filter { $0.hasSuffix(suffix) }.sorted().map { candidate.appendingPathComponent($0) }
        }
        return urls
    }

    // MARK: - Bytes on disk

    /// Every file the folder holds that the character format knows, by its
    /// path inside the folder: `Hero.rig.json`, `clips/walk.clip.json`,
    /// `skins/default.skin.json`, `images/torso.png`. Comparing two of these
    /// tells whether a folder changed, whoever wrote it.
    public static func contents(of wrapper: FileWrapper) -> [String: Data] {
        let suffixes = [clipsFolder: clipSuffix, skinsFolder: skinSuffix, imagesFolder: ".png"]
        var files: [String: Data] = [:]
        for (name, entry) in wrapper.fileWrappers ?? [:] {
            if name.hasSuffix(rigSuffix), let data = entry.regularFileContents {
                files[name] = data
            } else if let suffix = suffixes[name] {
                for (fileName, file) in entry.fileWrappers ?? [:] {
                    guard let data = file.regularFileContents else { continue }
                    let fileNameToMatch = name == imagesFolder ? fileName.lowercased() : fileName
                    if fileNameToMatch.hasSuffix(suffix) { files[name + "/" + fileName] = data }
                }
            }
        }
        return files
    }

    public static func contents(at url: URL) throws -> [String: Data] {
        contents(of: try FileWrapper(url: url, options: .immediate))
    }

    // MARK: - Checks

    /// The rig validates, there is at least one skin, every skin fits the
    /// rig, and every clip resolves against it.
    public static func validate(_ character: Character) throws {
        try character.rig.validate()
        guard !character.skins.isEmpty else { throw CharacterError.noSkins }
        var seenSkins: Set<String> = []
        for skin in character.skins {
            guard seenSkins.insert(skin.name).inserted else { throw CharacterError.duplicateSkin(skin.name) }
            do {
                try skin.validate(for: character.rig)
            } catch {
                throw CharacterError.skinDoesNotFit(skin: skin.name, reason: "\(error)")
            }
        }
        var seen: Set<String> = []
        for clip in character.clips {
            guard seen.insert(clip.name).inserted else { throw CharacterError.duplicateClip(clip.name) }
            do {
                _ = try clip.resolved(for: character.rig)
            } catch {
                throw CharacterError.clipDoesNotFit(clip: clip.name, reason: "\(error)")
            }
        }
    }

    // MARK: - Private

    /// A rig in today's shape, or a version 1 rig and the skin its
    /// attachments described.
    private static func readRig(_ data: Data) throws -> (rig: SkeletonDefinition, migratedSkin: Skin?) {
        do {
            return (try AnimationFiles.rig(from: data), nil)
        } catch SkeletonError.rigNeedsMigration {
            let migrated = try AnimationFiles.migrate(rigV1: data)
            return (migrated.rig, migrated.skin)
        }
    }

    private static func data(of wrapper: FileWrapper?, named name: String) throws -> Data {
        guard let data = wrapper?.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: name])
        }
        return data
    }
}

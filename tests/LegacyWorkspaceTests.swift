import Foundation
import XCTest
@testable import SangFilePro

final class LegacyWorkspaceTests: XCTestCase {
    private let fm = FileManager.default
    private var folder: URL!

    override func setUpWithError() throws {
        let documents = try XCTUnwrap(fm.urls(for: .documentDirectory, in: .userDomainMask).first)
        folder = documents.appendingPathComponent("Workspace", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder, fm.fileExists(atPath: folder.path) {
            try fm.removeItem(at: folder)
        }
    }

    func testExistingWorkspaceAndFavoritesSurviveReopening() throws {
        let oldFile = folder.appendingPathComponent("sổ tay.txt")
        let original = Data("Dữ liệu đã lưu".utf8)
        try original.write(to: oldFile)
        let key = folder.lastPathComponent + "/" + oldFile.lastPathComponent
        let defaults = UserDefaults.standard
        let savedFavorites = defaults.object(forKey: "favorites")
        defer { defaults.set(savedFavorites, forKey: "favorites") }
        defaults.set([key], forKey: "favorites")

        let reopened = Workspace()
        reopened.go(folder)
        XCTAssertEqual(reopened.entries.map(\.name), [oldFile.lastPathComponent])
        XCTAssertEqual(reopened.favoriteEntries().map(\.name), [oldFile.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: oldFile), original)
        reopened.clipboard = oldFile
        reopened.paste()
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("sổ tay (2).txt")), original)
        XCTAssertEqual(try Data(contentsOf: oldFile), original)
    }

    func testZipRoundTripAndListing() throws {
        let source = folder.appendingPathComponent("Docs", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        let data = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0) })
        try data.write(to: source.appendingPathComponent("ảnh.bin"))
        let zip = folder.appendingPathComponent("Docs.zip")
        try ArchiveTools.pack(source, to: zip)
        let listing = try ArchiveTools.inspect(zip)
        XCTAssertTrue(listing.paths.contains("Docs/ảnh.bin"))
        XCTAssertEqual(listing.bytes, UInt64(data.count))
        let output = folder.appendingPathComponent("restored", isDirectory: true)
        try ArchiveTools.unpack(zip, to: output)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent("Docs/ảnh.bin")), data)
        XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("ảnh.bin")), data)
    }

    func testBinaryPlistEditingPreservesFormatAndBackup() throws {
        try checkPlist(.binary)
    }

    func testXMLPlistEditingPreservesFormatAndBackup() throws {
        try checkPlist(.xml)
    }

    private func checkPlist(_ format: PropertyListSerialization.PropertyListFormat) throws {
        let file = folder.appendingPathComponent("settings.plist")
        let initial: [String: Any] = ["values": [42, 17], "active": true]
        let original = try PropertyListSerialization.data(fromPropertyList: initial, format: format, options: 0)
        try original.write(to: file)
        var detected = PropertyListSerialization.PropertyListFormat.xml
        let object = try PropertyListSerialization.propertyList(from: original, options: [], format: &detected)
        var count = 0
        var root = try PlistNode.decode(object, count: &count)
        try root.modify([.key("values"), .index(1)]) { $0 = try PlistNode.make(.integer, text: "81") }
        let edited = try PropertyListSerialization.data(fromPropertyList: root.foundation, format: detected, options: 0)
        try BackupWrite.save(edited, to: file, store: Workspace(), original: original)
        let committed = try Data(contentsOf: file)
        let decoded = try PropertyListSerialization.propertyList(from: committed, options: [], format: &detected)
        let values = try XCTUnwrap(decoded as? [String: Any])
        XCTAssertEqual(detected, format)
        XCTAssertEqual(values["values"] as? [Int], [42, 81])
        XCTAssertEqual(values["active"] as? Bool, true)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("settings.plist.bak")), original)
    }

    func testTrashRestoreDoesNotOverwrite() throws {
        let workspace = folder.appendingPathComponent("Local",isDirectory:true)
        try fm.createDirectory(at:workspace,withIntermediateDirectories:true)
        let service = try RecoveryStore(root:workspace,base:folder.appendingPathComponent("Recovery",isDirectory:true))
        let file = workspace.appendingPathComponent("test.txt")
        let first = Data("original".utf8)
        try first.write(to:file)
        try service.trash(file)
        XCTAssertFalse(fm.fileExists(atPath:file.path))
        let record = try XCTUnwrap(service.records(false).first)
        try Data("new".utf8).write(to:file)
        let restored = try service.restoreTrash(record)
        XCTAssertEqual(try Data(contentsOf:restored),first)
        XCTAssertEqual(try Data(contentsOf:file),Data("new".utf8))
        XCTAssertTrue(try service.records(false).isEmpty)
    }
    func testBackupVerifyRestoreAndCorruption() throws {
        let workspace = folder.appendingPathComponent("Local",isDirectory:true)
        try fm.createDirectory(at:workspace,withIntermediateDirectories:true)
        let service = try RecoveryStore(root:workspace,base:folder.appendingPathComponent("Recovery",isDirectory:true))
        let data = Data("backup".utf8)
        try data.write(to:workspace.appendingPathComponent("test.txt"))
        let record = try service.backup()
        try service.verify(record)
        let restored = try service.restoreBackup(record)
        XCTAssertEqual(try Data(contentsOf:restored.appendingPathComponent("Local/test.txt")),data)
        try Data("corrupt".utf8).write(to:service.backupURL(record))
        XCTAssertThrowsError(try service.verify(record))
        XCTAssertThrowsError(try service.restoreBackup(record))
    }

    func testVersionHistoryRestoresCopy() throws {
        let workspace = folder.appendingPathComponent("Local",isDirectory:true)
        try fm.createDirectory(at:workspace,withIntermediateDirectories:true)
        let service = try RecoveryStore(root:workspace,base:folder.appendingPathComponent("Recovery",isDirectory:true))
        let file = workspace.appendingPathComponent("note.txt")
        let backup = workspace.appendingPathComponent("note.txt.bak")
        try Data("new".utf8).write(to:file)
        try Data("old".utf8).write(to:backup)
        try service.recordVersion(original:file,backup:backup)
        let record = try XCTUnwrap(service.versions().first)
        let restored = try service.restoreVersion(record)
        XCTAssertEqual(try Data(contentsOf:restored),Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf:file),Data("new".utf8))
        try Data("changed".utf8).write(to:backup)
        XCTAssertThrowsError(try service.restoreVersion(record))
    }
    func testImportBackupAndRejectCorruptArchive() throws {
        let workspace = folder.appendingPathComponent("Local",isDirectory:true)
        try fm.createDirectory(at:workspace,withIntermediateDirectories:true)
        let service = try RecoveryStore(root:workspace,base:folder.appendingPathComponent("Recovery",isDirectory:true))
        let data = Data("portable".utf8)
        try data.write(to:workspace.appendingPathComponent("note.txt"))
        let zip = folder.appendingPathComponent("portable.zip")
        try ArchiveTools.pack(workspace,to:zip)
        let imported = try service.importBackup(zip)
        let restored = try service.restoreBackup(imported)
        XCTAssertEqual(try Data(contentsOf:restored.appendingPathComponent("Local/note.txt")),data)
        let corrupt = folder.appendingPathComponent("corrupt.zip")
        try Data("invalid".utf8).write(to:corrupt)
        XCTAssertThrowsError(try service.importBackup(corrupt))
        XCTAssertEqual(try service.records(true).count,1)
    }

    func testDownloadPolicyHTTPSAndLimits() throws {
        XCTAssertNotNil(DownloadPolicy.url("https://example.com/file.zip"))
        XCTAssertNil(DownloadPolicy.url("http://example.com/file.zip"))
        XCTAssertNil(DownloadPolicy.url("file:///tmp/test"))
        XCTAssertNil(DownloadPolicy.url("https://user:secret@example.com/a"))
        XCTAssertNoThrow(try DownloadPolicy.check(expected:100,received:50,capacity:DownloadPolicy.reserve+100))
        XCTAssertThrowsError(try DownloadPolicy.check(expected:DownloadPolicy.maxBytes+1,received:0,capacity:Int64.max))
        XCTAssertThrowsError(try DownloadPolicy.check(expected:-1,received:100,capacity:DownloadPolicy.reserve+99))
    }
    func testDownloadSafeNamesAndNoOverwrite() throws {
        let dest = try DownloadPolicy.folder(root:folder)
        XCTAssertEqual(try DownloadPolicy.folder(root:folder),dest)
        let name = DownloadPolicy.filename("../outside.txt")
        XCTAssertFalse(name.contains("/"))
        XCTAssertFalse(name.hasPrefix("."))
        let first = dest.appendingPathComponent("file.txt")
        try Data("old".utf8).write(to:first)
        let next = DownloadPolicy.unique(in:dest,name:"file.txt")
        XCTAssertNotEqual(first,next)
        XCTAssertEqual(try Data(contentsOf:first),Data("old".utf8))
    }

    func testWorkspaceScanAndCategories() throws {
        let nested = folder.appendingPathComponent("Nested",isDirectory:true)
        try fm.createDirectory(at:nested,withIntermediateDirectories:true)
        try Data("text".utf8).write(to:nested.appendingPathComponent("report.txt"))
        try Data([1,2]).write(to:folder.appendingPathComponent("photo.jpg"))
        try fm.createSymbolicLink(at:folder.appendingPathComponent("link"),withDestinationURL:nested)
        let result = WorkspaceScan.read(root:folder)
        XCTAssertEqual(result.counts[.documents],1)
        XCTAssertEqual(result.counts[.images],1)
        XCTAssertEqual(result.search("report",category:.all).count,1)
        XCTAssertEqual(result.search("",category:.images).count,1)
        XCTAssertFalse(result.entries.contains{$0.name == "link"})
        XCTAssertEqual(result.bytes,6)
    }
    func testWorkspaceScanLimit() throws {
        for i in 0..<3 { try Data([UInt8(i)]).write(to:folder.appendingPathComponent("\(i).bin")) }
        let scan = WorkspaceScan.read(root:folder,limit:2)
        XCTAssertTrue(scan.limited)
        XCTAssertEqual(scan.entries.count,2)
    }

    func testAdvancedEditorJSONValidationAndFormatting() throws {
        let formatted = try EditorTools.prettyJSON("{\"b\":2,\"a\":true}")
        XCTAssertNoThrow(try EditorTools.validate(formatted,ext:"json"))
        XCTAssertTrue(formatted.contains("\n"))
        XCTAssertThrowsError(try EditorTools.validate("{",ext:"json"))
    }
    func testAdvancedEditorXMLSafeFormatting() throws {
        XCTAssertEqual(try EditorTools.prettyXML("<root><item/></root>"),"<root>\n  <item/>\n</root>")
        XCTAssertThrowsError(try EditorTools.prettyXML("<root>Hello<b/>world</root>"))
        XCTAssertThrowsError(try EditorTools.validate("<root>",ext:"xml"))
    }
    func testAdvancedEditorSearchUndoAndCompare() throws {
        let input = "Hello hello"
        XCTAssertEqual(EditorTools.matches(input,needle:"hello",caseSensitive:false).count,2)
        XCTAssertEqual(try EditorTools.replaceAll(input,needle:"hello",replacement:"Hi",caseSensitive:false),"Hi Hi")
        var history = EditorHistory()
        history.record(input)
        XCTAssertEqual(history.undo("Hi Hi"),input)
        XCTAssertEqual(history.redo(input),"Hi Hi")
        XCTAssertEqual(EditorTools.diff("a\nb","a\nc").count,2)
    }

    func testWorkbenchFolderImportAndHiddenSearch() throws {
        let source = folder.appendingPathComponent("Source",isDirectory:true)
        let workspace = folder.appendingPathComponent("Target",isDirectory:true)
        try fm.createDirectory(at:source,withIntermediateDirectories:true)
        try fm.createDirectory(at:workspace,withIntermediateDirectories:true)
        try Data("hidden".utf8).write(to:source.appendingPathComponent(".note"))
        try Data("hello".utf8).write(to:source.appendingPathComponent("file.txt"))
        let imported = try WorkbenchFiles.importItem(source,into:workspace,root:workspace)
        XCTAssertEqual(try Data(contentsOf:imported.appendingPathComponent("file.txt")),Data("hello".utf8))
        XCTAssertTrue(WorkspaceScan.read(root:workspace,showHidden:true).entries.contains{$0.name == ".note"})
        XCTAssertFalse(WorkspaceScan.read(root:workspace,showHidden:false).entries.contains{$0.name == ".note"})
        let link = source.appendingPathComponent("link")
        try fm.createSymbolicLink(at:link,withDestinationURL:workspace)
        XCTAssertThrowsError(try WorkbenchFiles.importItem(source,into:workspace,root:workspace))
    }
    func testWorkbenchReplacePreservesOriginal() throws {
        let target = folder.appendingPathComponent("target.txt")
        let source = folder.appendingPathComponent("source.txt")
        try Data("old".utf8).write(to:target)
        try Data("new".utf8).write(to:source)
        let hash = try WorkbenchFiles.digest(target)
        let backup = try WorkbenchFiles.replace(target,with:source,root:folder,expectedHash:hash)
        XCTAssertEqual(try Data(contentsOf:backup),Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf:target),Data("new".utf8))
        XCTAssertThrowsError(try WorkbenchFiles.replace(target,with:source,root:folder,expectedHash:hash))
    }

    func testConnectedFolderPathValidation() throws {
        XCTAssertTrue(FolderAccess.valid(["Docs","file.txt"]))
        XCTAssertFalse(FolderAccess.valid(["..","outside.txt"]))
        XCTAssertFalse(FolderAccess.valid(["a/b"]))
        XCTAssertFalse(FolderAccess.valid([""]))
        let file = folder.appendingPathComponent("local.txt")
        try Data("test".utf8).write(to:file)
        XCTAssertEqual(try FolderAccess.child(folder,parts:["local.txt"]).lastPathComponent,"local.txt")
        let link = folder.appendingPathComponent("link")
        try fm.createSymbolicLink(at:link,withDestinationURL:folder.deletingLastPathComponent())
        XCTAssertThrowsError(try FolderAccess.child(folder,parts:["link"]))
    }

    func testCleanerFindsExactDuplicatesAndKeepsBackups() throws {
        try Data("abc".utf8).write(to:folder.appendingPathComponent("a.txt"))
        try Data("abc".utf8).write(to:folder.appendingPathComponent("b.txt"))
        try Data("abc".utf8).write(to:folder.appendingPathComponent("a.bak"))
        try Data("xyz".utf8).write(to:folder.appendingPathComponent("c.txt"))
        let result = CleanerTools.scan(root:folder)
        XCTAssertEqual(result.groups.count,1)
        XCTAssertEqual(result.groups.first?.entries.count,2)
        XCTAssertEqual(result.potential,3)
        XCTAssertTrue(CleanerTools.scan(root:folder,budget:1).limited)
    }
    func testCleanerRejectsDeletingAllOrChangedCopy() throws {
        let a = folder.appendingPathComponent("a.txt")
        let b = folder.appendingPathComponent("b.txt")
        try Data("abc".utf8).write(to:a)
        try Data("abc".utf8).write(to:b)
        let group = try XCTUnwrap(CleanerTools.scan(root:folder).groups.first)
        XCTAssertThrowsError(try CleanerTools.trashDuplicates(group,selection:Set([a,b]),root:folder))
        try Data("xyz".utf8).write(to:b)
        XCTAssertThrowsError(try CleanerTools.trashDuplicates(group,selection:Set([a]),root:folder))
        XCTAssertEqual(try Data(contentsOf:a),Data("abc".utf8))
    }

    func testDataPackageRoundTrip() throws {
        let item = folder.appendingPathComponent("sample.txt")
        let data = Data("sample".utf8)
        try data.write(to:item)
        let entry = Entry(url:item,folder:false,bytes:Int64(data.count),date:nil)
        let archive = try DataPackages.create([entry],root:folder,destination:folder)
        XCTAssertEqual(try DataPackages.verify(archive,root:folder,restore:false),1)
        XCTAssertEqual(try DataPackages.verify(archive,root:folder,restore:true),1)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("Data/sample.txt")),data)
        XCTAssertEqual(try Data(contentsOf:item),data)
    }

    func testSharedReplacementBackupAndConflict() throws {
        let source = folder.appendingPathComponent("source.json")
        let target = folder.appendingPathComponent("target.json")
        let new = Data("{\"a\":2}".utf8), old = Data("{\"a\":1}".utf8)
        try new.write(to:source); try old.write(to:target)
        let snapshot = try SharedReplacement.preview(source,target:target,root:folder)
        let backup = try SharedReplacement.replace(source,target:target,root:folder,expected:snapshot,requireScope:false)
        XCTAssertEqual(try Data(contentsOf:target),new)
        XCTAssertEqual(try Data(contentsOf:backup),old)
        XCTAssertThrowsError(try SharedReplacement.replace(source,target:target,root:folder,expected:snapshot,requireScope:false))
    }
    func testSharedReplacementFormatRules() throws {
        let source = folder.appendingPathComponent("source.json")
        let target = folder.appendingPathComponent("target.txt")
        try Data("{".utf8).write(to:source); try Data("old".utf8).write(to:target)
        XCTAssertFalse(SharedReplacement.matching(source,target))
        XCTAssertFalse(SharedReplacement.supports(folder.appendingPathComponent("app.ipa")))
        XCTAssertFalse(SharedReplacement.supports(folder.appendingPathComponent("library.dylib")))
        XCTAssertThrowsError(try SharedReplacement.validate(Data("{".utf8),ext:"json"))
        XCTAssertThrowsError(try SharedReplacement.preview(source,target:target,root:folder))
    }

    func testSangfilePackageManifestAndRestore() throws {
        let item = folder.appendingPathComponent("sample.json")
        let data = Data("{\"title\":\"example\"}".utf8)
        try data.write(to:item)
        let entry = Entry(url:item,folder:false,bytes:Int64(data.count),date:nil)
        let archive = try DataPackages.create([entry],root:folder,destination:folder,custom:true)
        XCTAssertEqual(archive.pathExtension,"sangfile")
        let manifest = try DataPackages.inspect(archive,root:folder)
        XCTAssertEqual(manifest.files.count,1)
        XCTAssertEqual(manifest.files.first?.path,"sample.json")
        XCTAssertEqual(manifest.files.first?.sha256,try WorkbenchFiles.digest(item))
        XCTAssertEqual(try DataPackages.verify(archive,root:folder,restore:true),1)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("Data/sample.json")),data)
        XCTAssertEqual(try Data(contentsOf:item),data)
    }
    func testSangfileInvalidArchiveRejected() throws {
        let bad = folder.appendingPathComponent("bad.sangfile")
        try Data("not a package".utf8).write(to:bad)
        XCTAssertThrowsError(try DataPackages.inspect(bad,root:folder))
    }

    func testLocalCacheCleanupLeavesDocumentsAndChangedFiles() throws {
        let cache = folder.appendingPathComponent("Cache",isDirectory:true)
        try fm.createDirectory(at:cache,withIntermediateDirectories:false)
        let a = cache.appendingPathComponent("a.tmp"), b = cache.appendingPathComponent("b.tmp")
        let document = folder.appendingPathComponent("document.txt")
        try Data("abc".utf8).write(to:a)
        try Data("xyz".utf8).write(to:b)
        try Data("keep".utf8).write(to:document)
        let snapshot = try LocalAppCache.inspect(cache)
        XCTAssertEqual(snapshot.bytes,6)
        try Data("changed".utf8).write(to:b)
        let result = try LocalAppCache.clean(snapshot,allowedDirectory:cache)
        XCTAssertEqual(result.count,1)
        XCTAssertEqual(result.bytes,3)
        XCTAssertEqual(result.skipped,1)
        XCTAssertTrue(fm.fileExists(atPath:document.path))
        XCTAssertTrue(fm.fileExists(atPath:b.path))
    }
    func testLocalCacheRejectsWrongRoot() throws {
        let cache = folder.appendingPathComponent("Cache",isDirectory:true)
        try fm.createDirectory(at:cache,withIntermediateDirectories:false)
        let file = cache.appendingPathComponent("file.tmp")
        try Data("x".utf8).write(to:file)
        let snapshot = try LocalAppCache.inspect(cache)
        XCTAssertThrowsError(try LocalAppCache.clean(snapshot,allowedDirectory:folder))
        XCTAssertTrue(fm.fileExists(atPath:file.path))
    }

    func testLocalCacheRejectsSameSizeContentChange() throws {
        let cache = folder.appendingPathComponent("Cache",isDirectory:true)
        try fm.createDirectory(at:cache,withIntermediateDirectories:false)
        let file = cache.appendingPathComponent("file.tmp")
        try Data("abc".utf8).write(to:file)
        let stamp = try XCTUnwrap(fm.attributesOfItem(atPath:file.path)[.modificationDate] as? Date)
        let snapshot = try LocalAppCache.inspect(cache)
        try Data("xyz".utf8).write(to:file)
        try fm.setAttributes([.modificationDate:stamp],ofItemAtPath:file.path)
        let result = try LocalAppCache.clean(snapshot,allowedDirectory:cache)
        XCTAssertEqual(result.count,0)
        XCTAssertEqual(result.skipped,1)
        XCTAssertEqual(try Data(contentsOf:file),Data("xyz".utf8))
    }

    func testEncryptedPackageRoundTripAndLegacyCompatibility() throws {
        let file = folder.appendingPathComponent("secret.json")
        let original = Data("{\"hello\":\"world\"}".utf8)
        try original.write(to:file)
        let entry = Entry(url:file,folder:false,bytes:Int64(original.count),date:nil)
        let password = "test-password-123"
        let archive = try DataPackages.create([entry],root:folder,destination:folder,custom:true,password:password)
        XCTAssertTrue(PackageCipher.isEncrypted(archive))
        XCTAssertThrowsError(try DataPackages.inspect(archive,root:folder))
        XCTAssertThrowsError(try DataPackages.inspect(archive,root:folder,restore:true,password:"incorrect-password"))
        XCTAssertFalse(fm.fileExists(atPath:folder.appendingPathComponent("Data").path))
        XCTAssertEqual(try DataPackages.inspect(archive,root:folder,password:password).files.first?.sha256,try WorkbenchFiles.digest(file))
        XCTAssertEqual(try DataPackages.verify(archive,root:folder,restore:true,password:password),1)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("Data/secret.json")),original)
        let legacy = try DataPackages.create([entry],root:folder,destination:folder,custom:true)
        XCTAssertFalse(PackageCipher.isEncrypted(legacy))
        XCTAssertEqual(try DataPackages.inspect(legacy,root:folder).version,1)
    }

    func testEncryptedPackageTamperingAndRandomness() throws {
        let plain = Data("sample content".utf8)
        let password = "test-password-123"
        let a = try PackageCipher.seal(plain,password:password)
        let b = try PackageCipher.seal(plain,password:password)
        XCTAssertNotEqual(a,b)
        XCTAssertEqual(try PackageCipher.open(a,password:password),plain)
        XCTAssertThrowsError(try PackageCipher.open(a,password:"wrong-password"))
        var corrupted = a
        corrupted[corrupted.count-1] ^= 1
        XCTAssertThrowsError(try PackageCipher.open(corrupted,password:password))
        var changedSalt = a
        changedSalt[8] ^= 1
        XCTAssertThrowsError(try PackageCipher.open(changedSalt,password:password))
        XCTAssertThrowsError(try PackageCipher.open(Data(a.prefix(20)),password:password))
        XCTAssertThrowsError(try PackageCipher.seal(plain,password:"short"))
    }

    func testPackageLibraryCatalogAndSearch() throws {
        let sub = folder.appendingPathComponent("Nested",isDirectory:true)
        try fm.createDirectory(at:sub,withIntermediateDirectories:false)
        let package = sub.appendingPathComponent("Example.sangfile")
        let txt = folder.appendingPathComponent("ignored.txt")
        try Data("unverified package".utf8).write(to:package)
        try Data("ignore".utf8).write(to:txt)
        let scan = PackageLibraryIndex.scan(root:folder)
        XCTAssertEqual(scan.0.count,1)
        XCTAssertEqual(scan.0.first?.relativePath,"Nested/Example.sangfile")
        let item = try XCTUnwrap(scan.0.first)
        var note = PackageAnnotation()
        note.title = "My Package"; note.author = "Example Author"; note.category = "Archive"; note.favorite = true
        let annotations = [item.id:LibraryAnnotationRecord(stamp:item.stamp,annotation:note)]
        let catalog = folder.appendingPathComponent("catalog.json")
        try PackageLibraryIndex.save(annotations,to:catalog)
        let persisted = try PackageLibraryIndex.load(catalog)
        XCTAssertEqual(PackageLibraryIndex.annotation(item,persisted),note)
        XCTAssertEqual(PackageLibraryIndex.matching(scan.0,annotations:persisted,query:"example author",category:"Archive",favoritesOnly:true).count,1)
        XCTAssertTrue(PackageLibraryIndex.matching(scan.0,annotations:persisted,query:"other",category:"",favoritesOnly:false).isEmpty)
        try Data("changed length".utf8).write(to:package)
        let changed = try XCTUnwrap(PackageLibraryIndex.scan(root:folder).0.first)
        XCTAssertEqual(PackageLibraryIndex.annotation(changed,persisted),PackageAnnotation())
    }

    func testPackageLibraryRejectsInvalidAnnotationsAndPreservesCatalog() throws {
        let catalog = folder.appendingPathComponent("catalog.json")
        try PackageLibraryIndex.save([:],to:catalog)
        var note = PackageAnnotation()
        note.cover = Data(repeating:0,count:65537)
        XCTAssertThrowsError(try PackageLibraryIndex.save(["a":LibraryAnnotationRecord(stamp:"test",annotation:note)],to:catalog))
        XCTAssertTrue(try PackageLibraryIndex.load(catalog).isEmpty)
        try Data("corrupt JSON".utf8).write(to:catalog)
        XCTAssertThrowsError(try PackageLibraryIndex.load(catalog))
    }

    func testReplacementHistoryAndVerifiedRestore() throws {
        let source = folder.appendingPathComponent("source.json")
        let target = folder.appendingPathComponent("target.json")
        let old = Data("{\"x\":1}".utf8), new = Data("{\"x\":2}".utf8)
        try old.write(to:target); try new.write(to:source)
        let p = try SharedReplacement.preview(source,target:target,root:folder)
        XCTAssertEqual(p.targetText,String(data:old,encoding:.utf8))
        XCTAssertEqual(p.sourceText,String(data:new,encoding:.utf8))
        let backup = try SharedReplacement.replace(source,target:target,root:folder,expected:p,requireScope:false)
        let history = try ReplacementHistory.records(folder)
        XCTAssertEqual(history.count,1)
        let record = try XCTUnwrap(history.first)
        XCTAssertTrue(record.completed)
        XCTAssertEqual(record.originalHash,SharedReplacement.hash(old))
        XCTAssertEqual(try ReplacementHistory.backup(record,root:folder),backup)
        let restore = try SharedReplacement.preview(backup,target:target,root:folder)
        try ReplacementHistory.checkRestore(record,source:backup,target:target,preview:restore,root:folder)
        let secondBackup = try SharedReplacement.replace(backup,target:target,root:folder,expected:restore,requireScope:false)
        XCTAssertEqual(try Data(contentsOf:target),old)
        XCTAssertEqual(try Data(contentsOf:secondBackup),new)
        XCTAssertEqual(try ReplacementHistory.records(folder).count,2)
    }
    func testReplacementRejectsStaleRestoreAndTamperedBackup() throws {
        let source = folder.appendingPathComponent("source.json")
        let target = folder.appendingPathComponent("target.json")
        try Data("{\"x\":1}".utf8).write(to:target)
        try Data("{\"x\":2}".utf8).write(to:source)
        let p = try SharedReplacement.preview(source,target:target,root:folder)
        let backup = try SharedReplacement.replace(source,target:target,root:folder,expected:p,requireScope:false)
        let record = try XCTUnwrap(ReplacementHistory.records(folder).first)
        try Data("{\"x\":3}".utf8).write(to:target)
        let restore = try SharedReplacement.preview(backup,target:target,root:folder)
        XCTAssertThrowsError(try ReplacementHistory.checkRestore(record,source:backup,target:target,preview:restore,root:folder))
        XCTAssertThrowsError(try SharedReplacement.preview(source,target:backup,root:folder))
        try Data("{\"x\":4}".utf8).write(to:backup)
        XCTAssertThrowsError(try ReplacementHistory.backup(record,root:folder))
    }
    func testReplacementRejectsDisguisedExecutableAndInvalidImage() throws {
        XCTAssertThrowsError(try SharedReplacement.validate(Data([0xcf,0xfa,0xed,0xfe,0]),ext:"bin"))
        XCTAssertThrowsError(try SharedReplacement.validate(Data([0x7f,0x45,0x4c,0x46]),ext:"dat"))
        XCTAssertThrowsError(try SharedReplacement.validate(Data("not an image".utf8),ext:"png"))
        XCTAssertNoThrow(try SharedReplacement.validate(Data("plain text".utf8),ext:"txt"))
    }

    func testStorageProSelectionAndManagedCacheProtection() throws {
        let root = folder.appendingPathComponent("Caches",isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        let chosen = root.appendingPathComponent("preview.cache")
        let other = root.appendingPathComponent("other.cache")
        let db = root.appendingPathComponent("cache.db")
        let webkit = root.appendingPathComponent("WebKit",isDirectory:true)
        try fm.createDirectory(at:webkit,withIntermediateDirectories:false)
        let web = webkit.appendingPathComponent("managed.cache")
        let document = folder.appendingPathComponent("document.txt")
        for url in [chosen,other,db,web,document] { try Data("abc".utf8).write(to:url) }
        let snapshot = try LocalAppCache.inspect(root,excludeManaged:true)
        XCTAssertEqual(Set(snapshot.entries.map{$0.name}),Set(["preview.cache","other.cache"]))
        let selected = snapshot.selecting(Set(snapshot.entries.filter{$0.name == "preview.cache"}.map{$0.url}))
        let result = try LocalAppCache.clean(selected,allowedDirectory:root,excludeManaged:true)
        XCTAssertEqual(result.count,1)
        XCTAssertEqual(result.bytes,3)
        XCTAssertFalse(fm.fileExists(atPath:chosen.path))
        for url in [other,db,web,document] { XCTAssertTrue(fm.fileExists(atPath:url.path)) }
    }

    func testStorageProManagedCacheRecheckedAtDeletion() throws {
        let root = folder.appendingPathComponent("Caches",isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        let managed = root.appendingPathComponent("network.sqlite")
        try Data("abc".utf8).write(to:managed)
        let snapshot = try LocalAppCache.inspect(root)
        XCTAssertEqual(snapshot.entries.count,1)
        let result = try LocalAppCache.clean(snapshot,allowedDirectory:root,excludeManaged:true)
        XCTAssertEqual(result.count,0)
        XCTAssertEqual(result.skipped,1)
        XCTAssertTrue(fm.fileExists(atPath:managed.path))
    }

    func testDeviceStorageReadingHasConsistentValues() throws {
        let reading = try DeviceStorageReading.read(folder)
        XCTAssertGreaterThan(reading.capacity,0)
        XCTAssertGreaterThanOrEqual(reading.free,0)
        XCTAssertLessThanOrEqual(reading.free,reading.capacity)
    }

    func testAdvancedComparisonByteOffsetsAndTail() async throws {
        let a = folder.appendingPathComponent("a.bin"),b = folder.appendingPathComponent("b.bin")
        try Data([1,2,3,4]).write(to:a);try Data([1,9,3,4,5]).write(to:b)
        let result = try await AdvancedComparison.compare(a,b,root:folder)
        XCTAssertEqual(result.differingBytes,2)
        XCTAssertEqual(result.firstDifference,1)
        XCTAssertEqual(result.offsets,[1,4])
        XCTAssertFalse(result.identical)
        let equal = try await AdvancedComparison.compare(a,a,root:folder)
        XCTAssertTrue(equal.identical)
        XCTAssertNil(equal.firstDifference)
    }
    func testAdvancedComparisonStructuredJSONAndPlist() async throws {
        let a = folder.appendingPathComponent("a.json"),b = folder.appendingPathComponent("b.json")
        try Data("{\"a\":1,\"b\":2}".utf8).write(to:a)
        try Data("{\"b\":2, \"a\":1}".utf8).write(to:b)
        let result = try await AdvancedComparison.compare(a,b,root:folder)
        XCTAssertFalse(result.identical)
        XCTAssertEqual(result.leftText,result.rightText)
        XCTAssertEqual(result.structuredNote,"JSON có cùng dạng chuẩn hóa.")
        XCTAssertNil(AdvancedComparison.canonicalJSON(Data("{".utf8)))
        let value = ["name":"sample"]
        let binary = try PropertyListSerialization.data(fromPropertyList:value,format:.binary,options:0)
        let xml = try PropertyListSerialization.data(fromPropertyList:value,format:.xml,options:0)
        XCTAssertEqual(AdvancedComparison.canonicalPlist(binary),AdvancedComparison.canonicalPlist(xml))
    }
    func testAdvancedAnalysisSignatureEncodingAndHashCheck() async throws {
        let file = folder.appendingPathComponent("wrong.txt")
        try Data([137,80,78,71,13,10,26,10]).write(to:file)
        let a = try await FileAnalyzer.analyze(url:file,workspaceURL:folder)
        XCTAssertEqual(a.signature,"PNG")
        XCTAssertNotNil(a.extensionWarning)
        XCTAssertEqual(a.headerHex,"89 50 4E 47 0D 0A 1A 0A")
        XCTAssertEqual(AdvancedComparison.hashMatches(a.sha256.uppercased(),actual:a.sha256),true)
        XCTAssertNil(AdvancedComparison.hashMatches("bad",actual:a.sha256))
        XCTAssertEqual(FileAnalyzer.encoding(for:Data([0xff,0xfe,0,0]),complete:true),"UTF-32 LE (BOM)")
        XCTAssertEqual(FileAnalyzer.encoding(for:Data("Tiếng Việt".utf8),complete:true),"UTF-8 hợp lệ")
    }
    func testAdvancedComparisonRejectsSymlink() async throws {
        let a = folder.appendingPathComponent("a.txt"),b = folder.appendingPathComponent("b.txt")
        try Data("example".utf8).write(to:a)
        try fm.createSymbolicLink(at:b,withDestinationURL:a)
        do {
            _ = try await AdvancedComparison.compare(a,b,root:folder)
            XCTFail("Symbolic link should be refused")
        } catch { }
    }

    func testStorageInventoryProtectsPackagesAndBackups() throws {
        let backups = folder.appendingPathComponent("External Backups",isDirectory:true)
        try fm.createDirectory(at:backups,withIntermediateDirectories:false)
        let a = folder.appendingPathComponent("a.txt"), b = folder.appendingPathComponent("b.txt")
        let package = folder.appendingPathComponent("old.sangfile")
        let backup = backups.appendingPathComponent("copy.txt")
        let data = Data("identical".utf8)
        for url in [a,b,package,backup] { try data.write(to:url) }
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:1000)],ofItemAtPath:package.path)
        let inventory = StorageInventory.read(root:folder)
        XCTAssertEqual(inventory.files,4)
        XCTAssertEqual(inventory.total,Int64(data.count*4))
        XCTAssertEqual(inventory.protectedBytes,Int64(data.count*2))
        XCTAssertEqual(inventory.oldPackages.map{$0.name},["old.sangfile"])
        XCTAssertEqual(inventory.duplicates.groups.count,1)
        XCTAssertEqual(Set(inventory.duplicates.groups.first?.entries.map{$0.name} ?? []),Set(["a.txt","b.txt"]))
    }
    func testLargeFileTrashCanRestoreAndSkipsChangedFile() throws {
        let a = folder.appendingPathComponent("large.bin"), b = folder.appendingPathComponent("changed.bin")
        let data = Data(repeating:7,count:10*1024*1024)
        try data.write(to:a);try data.write(to:b)
        let inventory = StorageInventory.read(root:folder)
        XCTAssertEqual(inventory.large.count,2)
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:1000)],ofItemAtPath:b.path)
        let recoveryRoot = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:recoveryRoot) }
        let service = try RecoveryStore(root:folder,base:recoveryRoot)
        let result = try StorageInventory.trashLarge(inventory.large,root:folder,recovery:service)
        XCTAssertEqual(result.count,1)
        XCTAssertEqual(result.skipped,1)
        XCTAssertEqual(result.bytes,Int64(data.count))
        XCTAssertTrue(fm.fileExists(atPath:b.path))
        XCTAssertFalse(fm.fileExists(atPath:a.path))
        let record = try XCTUnwrap(service.records(false).first)
        XCTAssertEqual(try Data(contentsOf:service.restoreTrash(record)),data)
    }
    func testStorageInventoryRejectsFakeLargeBackupSelection() throws {
        let file = folder.appendingPathComponent("sample.bak")
        try Data(repeating:1,count:10*1024*1024).write(to:file)
        let attrs = try fm.attributesOfItem(atPath:file.path)
        let item = Entry(url:file,folder:false,bytes:10*1024*1024,date:attrs[.modificationDate] as? Date)
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:base) }
        let service = try RecoveryStore(root:folder,base:base)
        let result = try StorageInventory.trashLarge([item],root:folder,recovery:service)
        XCTAssertEqual(result.count,0);XCTAssertEqual(result.skipped,1)
        XCTAssertTrue(fm.fileExists(atPath:file.path))
    }

    func testBoundedReadAndDiskSpacePreflight() throws {
        let url = folder.appendingPathComponent("sample.txt")
        let content = Data("example".utf8)
        try content.write(to:url)
        XCTAssertEqual(try WorkbenchFiles.readBounded(url,limit:7),content)
        XCTAssertThrowsError(try WorkbenchFiles.readBounded(url,limit:6))
        XCTAssertThrowsError(try WorkbenchFiles.readBounded(folder,limit:100))
        XCTAssertThrowsError(try WorkbenchFiles.requireSpace(folder,bytes:100,available:99))
        XCTAssertNoThrow(try WorkbenchFiles.requireSpace(folder,bytes:100,available:100))
    }
    func testArchiveRefusesRecursiveDestinationAndOverwrite() throws {
        let source = folder.appendingPathComponent("Source",isDirectory:true)
        try fm.createDirectory(at:source,withIntermediateDirectories:false)
        try Data("hello".utf8).write(to:source.appendingPathComponent("file.txt"))
        let recursive = source.appendingPathComponent("recursive.zip")
        XCTAssertThrowsError(try ArchiveTools.pack(source,to:recursive))
        XCTAssertFalse(fm.fileExists(atPath:recursive.path))
        let existing = folder.appendingPathComponent("existing.zip")
        let original = Data("existing content".utf8)
        try original.write(to:existing)
        XCTAssertThrowsError(try ArchiveTools.pack(source,to:existing))
        XCTAssertEqual(try Data(contentsOf:existing),original)
    }
    func testPackageAggregatePreflightRejectsOverLimitBeforeCopying() throws {
        let a = folder.appendingPathComponent("large-a.bin")
        let b = folder.appendingPathComponent("large-b.bin")
        for url in [a,b] {
            XCTAssertTrue(fm.createFile(atPath:url.path,contents:nil))
            let handle = try FileHandle(forWritingTo:url)
            try handle.truncate(atOffset:300*1024*1024)
            try handle.close()
        }
        let entries = [a,b].map{Entry(url:$0,folder:false,bytes:300*1024*1024,date:nil)}
        XCTAssertThrowsError(try DataPackages.create(entries,root:folder,destination:folder,custom:true))
        XCTAssertFalse(fm.fileExists(atPath:folder.appendingPathComponent("SangFile-Data.sangfile").path))
    }

    func testDragonProEncryptedPackageRecoveryWorkflow() async throws {
        let source = folder.appendingPathComponent("notes.txt")
        let original = Data("SangFile Dragon Pro".utf8)
        try original.write(to:source)
        let item = Entry(url:source,folder:false,bytes:Int64(original.count),date:nil)
        let package = try DataPackages.create([item],root:folder,destination:folder,custom:true,password:"test-password-4")
        XCTAssertTrue(PackageCipher.isEncrypted(package))
        let manifest = try DataPackages.inspect(package,root:folder,password:"test-password-4")
        XCTAssertEqual(manifest.files.count,1)
        XCTAssertEqual(manifest.files.first?.sha256,try WorkbenchFiles.digest(source))
        let restoredCount = try DataPackages.verify(package,root:folder,restore:true,password:"test-password-4")
        XCTAssertEqual(restoredCount,1)
        let restored = folder.appendingPathComponent("Data/notes.txt")
        XCTAssertEqual(try Data(contentsOf:restored),original)
        let comparison = try await AdvancedComparison.compare(source,restored,root:folder)
        XCTAssertTrue(comparison.identical)
        XCTAssertFalse(CleanerTools.eligible(Entry(url:package,folder:false,bytes:1,date:nil),root:folder))
    }

    func testAppDataExplorerHiddenFilesAndNestedFolders() throws {
        let hidden = folder.appendingPathComponent(".hidden.txt")
        let visible = folder.appendingPathComponent("visible.txt")
        let nested = folder.appendingPathComponent("Nested",isDirectory:true)
        try Data("hidden".utf8).write(to:hidden)
        try Data("visible".utf8).write(to:visible)
        try fm.createDirectory(at:nested,withIntermediateDirectories:false)
        try Data([1,2]).write(to:nested.appendingPathComponent("child.bin"))
        let all = try AppDataBrowser.list(root:folder,parts:[],showHidden:true)
        XCTAssertEqual(Set(all.rows.map{$0.name}),Set([".hidden.txt","visible.txt","Nested"]))
        let filtered = try AppDataBrowser.list(root:folder,parts:[],showHidden:false)
        XCTAssertFalse(filtered.rows.contains{$0.name == ".hidden.txt"})
        let children = try AppDataBrowser.list(root:folder,parts:["Nested"],showHidden:true)
        XCTAssertEqual(children.rows.first?.name,"child.bin")
        XCTAssertEqual(children.rows.first?.bytes,2)
        XCTAssertTrue(try AppDataBrowser.list(root:folder,parts:[],showHidden:true,limit:1).limited)
    }

    func testAppDataExplorerRejectsParentAndSymlink() throws {
        let target = folder.appendingPathComponent("Target",isDirectory:true)
        try fm.createDirectory(at:target,withIntermediateDirectories:false)
        let link = folder.appendingPathComponent("Link")
        try fm.createSymbolicLink(at:link,withDestinationURL:target)
        XCTAssertThrowsError(try AppDataBrowser.list(root:folder,parts:[".."],showHidden:true))
        XCTAssertThrowsError(try AppDataBrowser.list(root:folder,parts:["Link"],showHidden:true))
        XCTAssertFalse(try AppDataBrowser.list(root:folder,parts:[],showHidden:true).rows.contains{$0.name == "Link"})
    }

    func testSmartLibraryCombinedFilters() throws {
        let now = Date(timeIntervalSince1970:2000000)
        let entries = [
            Entry(url:folder.appendingPathComponent("Report.PDF"),folder:false,bytes:12*1024*1024,date:now),
            Entry(url:folder.appendingPathComponent("report-old.pdf"),folder:false,bytes:15*1024*1024,date:now.addingTimeInterval(-10*86400)),
            Entry(url:folder.appendingPathComponent(".report.pdf"),folder:false,bytes:13*1024*1024,date:now),
            Entry(url:folder.appendingPathComponent("report.txt"),folder:false,bytes:12*1024*1024,date:now)
        ]
        let filter = SmartLibraryFilter(query:"report",category:"Tài liệu",fileExtension:".pdf",minimumMiB:10,modifiedWithinDays:7,includeHidden:false,sort:"Dung lượng")
        XCTAssertEqual(filter.results(entries,now:now).map{$0.name},["Report.PDF"])
    }
    func testSmartLibraryPresetRoundTripAndLimits() throws {
        let preset = SmartLibraryPreset(id:UUID(),name:"Tài liệu mới",filter:SmartLibraryFilter(modifiedWithinDays:7))
        let data = try SmartLibraryPresets.encode([preset])
        XCTAssertEqual(SmartLibraryPresets.decode(data)?.first?.filter,preset.filter)
        XCTAssertNil(SmartLibraryPresets.decode(Data("bad".utf8)))
        XCTAssertThrowsError(try SmartLibraryPresets.encode([preset,preset]))
        XCTAssertFalse(SmartLibraryFilter(minimumMiB:-1).valid)
    }

    func testDocumentStudioFindsLinesAndHonorsCase() throws {
        let file = folder.appendingPathComponent("notes.txt")
        try Data("first\nDragon Pro\nlast dragon\n".utf8).write(to:file)
        let hidden = folder.appendingPathComponent(".private.txt")
        try Data("Dragon".utf8).write(to:hidden)
        let report = DocumentStudio.search(root:folder,query:"dragon",caseSensitive:false,hidden:false)
        XCTAssertEqual(report.hits.map{$0.line},[2,3])
        XCTAssertTrue(report.hits.allSatisfy{$0.entry.name == "notes.txt"})
        let exact = DocumentStudio.search(root:folder,query:"Dragon",caseSensitive:true,hidden:false)
        XCTAssertEqual(exact.hits.map{$0.line},[2])
    }
    func testDocumentStudioRejectsBinaryAndOverLimit() throws {
        let file = folder.appendingPathComponent("binary.txt")
        try Data([0,1,2]).write(to:file)
        XCTAssertThrowsError(try DocumentStudio.text(file,root:folder))
        let big = folder.appendingPathComponent("large.txt")
        try Data(repeating:65,count:DocumentStudio.perFile+1).write(to:big)
        XCTAssertThrowsError(try DocumentStudio.text(big,root:folder))
        let report = DocumentStudio.search(root:folder,query:"A",caseSensitive:true,hidden:true)
        XCTAssertEqual(report.skipped,2)
        XCTAssertTrue(report.hits.isEmpty)
    }
    func testDocumentStudioReadsUTF16AndRefusesSymlinks() throws {
        let file = folder.appendingPathComponent("unicode.txt")
        let data = try XCTUnwrap("Tiếng Việt".data(using:.utf16))
        try data.write(to:file)
        XCTAssertEqual(try DocumentStudio.text(file,root:folder),"Tiếng Việt")
        let link = folder.appendingPathComponent("link.txt")
        try fm.createSymbolicLink(at:link,withDestinationURL:file)
        XCTAssertThrowsError(try DocumentStudio.text(link,root:folder))
    }

    func testAppDataHubImportsAreSeparateAndPreserveOriginal() throws {
        let source = folder.appendingPathComponent("notes.txt")
        let original = Data("sample export".utf8)
        try original.write(to:source)
        let a = try AppDataHub.importCopy(source,root:folder,group:"TikTok")
        let b = try AppDataHub.importCopy(source,root:folder,group:"Free Fire")
        XCTAssertNotEqual(a,b)
        XCTAssertEqual(try Data(contentsOf:a),original)
        XCTAssertEqual(try Data(contentsOf:b),original)
        XCTAssertEqual(try Data(contentsOf:source),original)
        let c = try AppDataHub.importCopy(source,root:folder,group:"TikTok")
        XCTAssertNotEqual(a,c)
        let base = try AppDataHub.directory(root:folder,group:"TikTok")
        let scan = WorkspaceScan.read(root:base,limit:5000,showHidden:true)
        XCTAssertEqual(scan.entries.filter{!$0.folder}.count,2)
        XCTAssertEqual(scan.bytes,Int64(original.count*2))
    }
    func testAppDataHubCustomGroupAndPathSafety() throws {
        _ = try AppDataHub.directory(root:folder,group:"My exports",create:true)
        XCTAssertTrue(try AppDataHub.groups(root:folder).contains("My exports"))
        XCTAssertThrowsError(try AppDataHub.directory(root:folder,group:"../bad",create:true))
        let hub = try AppDataHub.directory(root:folder)
        let target = folder.appendingPathComponent("target",isDirectory:true)
        try fm.createDirectory(at:target,withIntermediateDirectories:false)
        try fm.createSymbolicLink(at:hub.appendingPathComponent("Linked"),withDestinationURL:target)
        XCTAssertThrowsError(try AppDataHub.directory(root:folder,group:"Linked",create:true))
    }
}

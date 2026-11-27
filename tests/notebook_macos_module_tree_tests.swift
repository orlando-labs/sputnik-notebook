import Foundation

@main struct ModuleTreeTests {
    static func main() {
        let modules = ["zebra", "models.image.encoder", "alpha", "models.audio.reader", "Beta", "models.image.decoder"]
        let rows = notebookModuleSidebarEntries(modules)
        precondition(rows.map(\.id) == ["module:alpha", "module:Beta", "folder:models", "folder:models.audio", "module:models.audio.reader", "folder:models.image", "module:models.image.decoder", "module:models.image.encoder", "module:zebra"])
        precondition(rows.map(\.depth) == [0, 0, 0, 1, 2, 1, 2, 2, 0])
        precondition(notebookModuleSidebarEntries(modules, collapsed: ["models.image"]).map(\.id) == ["module:alpha", "module:Beta", "folder:models", "folder:models.audio", "module:models.audio.reader", "folder:models.image", "module:zebra"])
        precondition(notebookModuleSidebarEntries([], collapsed: ["models"]).isEmpty)
        precondition(notebookModuleSidebarEntries(["models", "models.encoder"]).map(\.id) == ["folder:models", "module:models", "module:models.encoder"])
        print("notebook module tree tests passed")
    }
}

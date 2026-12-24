//
//  CADContextMenu.swift
//  Stratum CNC
//
//  The menu of a right click on a selected object: the modify tools that work on the selection, Delete and
//  Clear Selection. A modify tool picked here is the same as picked in the title bar, with the selection
//  it already has.
//

#if os(macOS)
import AppKit

@MainActor
enum CADContextMenu {

    /// The tools of the menu, in the order of the title bar, in two groups.
    private static let moveTools: [ModifyTool] = [.move, .copy, .rotate, .scale, .mirror]
    private static let cornerTools: [ModifyTool] = [.fillet, .chamfer]
    private static let patternTools: [ModifyTool] = [.rectangularPattern, .circularPattern]

    static func make(for model: CADModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for tool in moveTools {
            menu.addItem(item(tool.title, symbol: tool.symbol) {
                model.modifyTool = tool
            })
        }
        menu.addItem(.separator())
        for tool in cornerTools {
            menu.addItem(item(tool.title, symbol: tool.symbol) {
                model.startCorner(tool)
            })
        }
        menu.addItem(.separator())
        for tool in patternTools {
            menu.addItem(item(tool.title, symbol: tool.symbol) {
                model.modifyTool = tool
            })
        }
        menu.addItem(.separator())
        menu.addItem(item("Delete", symbol: "trash") {
            model.deleteSelection()
        })
        menu.addItem(item("Clear Selection", symbol: "xmark.circle") {
            model.clearSelection()
        })
        return menu
    }

    private static func item(_ title: String, symbol: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run: run)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.performDelete), keyEquivalent: "")
        item.target = action
        // A menu item does not keep its target alive, so the item holds it
        item.representedObject = action
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}

/// Runs the closure of one menu item.
private final class MenuAction: NSObject {

    private let run: () -> Void

    init(run: @escaping () -> Void) {
        self.run = run
    }

    @objc func performDelete() {
        run()
    }
}
#endif

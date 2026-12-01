import AppKit

// Standard text fields in a menu item, with a shared trailing status column.
enum DisplayMenuRow {
    static func width(for rows: [(name: String, state: String)], font: NSFont) -> CGFloat {
        let nameWidth = rows.map { textWidth($0.name, font: font) }.max() ?? 0
        let stateWidth = rows.map { textWidth($0.state, font: font) }.max() ?? 0
        return max(240, min(420, ceil(nameWidth + stateWidth + 60)))
    }

    static func item(name: String, state: String, width: CGFloat, stateWidth: CGFloat, font: NSFont) -> NSMenuItem {
        let title = "\(name), \(state)"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        let nameField = NSTextField(labelWithString: name)
        let stateField = NSTextField(labelWithString: state)
        for field in [nameField, stateField] {
            field.font = font
            field.setAccessibilityElement(false)
        }
        let height = max(22, ceil(nameField.fittingSize.height) + 6)
        let textHeight = ceil(nameField.fittingSize.height)
        let y = (height - textHeight) / 2
        let statusWidth = min(stateWidth, max(0, width - 100))
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.autoresizingMask = [.width]
        nameField.frame = NSRect(x: 20, y: y, width: max(40, width - statusWidth - 60), height: textHeight)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.autoresizingMask = [.width]
        stateField.frame = NSRect(x: width - statusWidth - 20, y: y, width: statusWidth, height: textHeight)
        stateField.alignment = .right
        stateField.lineBreakMode = .byTruncatingTail
        stateField.textColor = .secondaryLabelColor
        stateField.autoresizingMask = [.minXMargin]
        view.addSubview(nameField)
        view.addSubview(stateField)
        view.toolTip = title
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityLabel(title)
        item.view = view
        return item
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

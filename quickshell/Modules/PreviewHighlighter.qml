pragma ComponentBehavior: Bound

import QtQuick
import org.kde.syntaxhighlighting

QtObject {
    id: root

    property var textDocument: null
    property string fileName: ""
    property bool lightMode: false

    readonly property var _highlighter: SyntaxHighlighter {
        textEdit: root.textDocument
        definition: root.fileName !== "" ? Repository.definitionForFileName(root.fileName) : Repository.definitionForName("None")
        theme: Repository.defaultTheme(root.lightMode ? Repository.LightTheme : Repository.DarkTheme)
    }
}

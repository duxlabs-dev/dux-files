pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Common
import qs.DCommon.Widgets

DMenu {
    id: menu

    // Rows are { label, icon, shortcut, action } or { separator: true }.
    property var entries: []

    readonly property string copiedNotice: I18n.tr("Copied", "toast after copying files")

    function present(source, pointX, pointY, rows) {
        entries = rows;
        const point = source.mapToItem(anchorItem, pointX, pointY);
        openAt(point.x, point.y);
    }

    // context is what sits under the pointer: { link, selection, table, image }.
    function contextRows(context) {
        const rows = [];
        const link = context?.link ?? "";
        const selection = context?.selection ?? "";
        const table = context?.table ?? "";
        const image = context?.image ?? "";
        if (image !== "")
            rows.push({
                "label": I18n.tr("Copy image file", "context menu entry copying the image under the pointer in a previewed document as a file"),
                "icon": "image",
                "action": () => {
                    ClipboardService.copy([image]);
                    ToastService.info(menu.copiedNotice);
                }
            });
        if (/^(https?|mailto):/i.test(link)) {
            rows.push({
                "label": I18n.tr("Open link", "context menu entry opening the link under the pointer in a previewed document"),
                "icon": "open_in_new",
                "action": () => DuxFilesService.openUri(link)
            });
            rows.push({
                "label": I18n.tr("Copy link", "context menu entry copying the address of the link under the pointer"),
                "icon": "link",
                "action": () => PreviewHooks.copyText(link, menu.copiedNotice)
            });
            rows.push({
                "separator": true
            });
        }
        if (selection !== "")
            rows.push({
                "label": I18n.tr("Copy", "context menu entry copying the selection"),
                "icon": "content_copy",
                "shortcut": "Ctrl+C",
                "action": () => PreviewHooks.copyText(selection, menu.copiedNotice)
            });
        if (table !== "")
            rows.push({
                "label": I18n.tr("Copy table", "context menu entry copying the table under the pointer as tab-separated text"),
                "icon": "table_chart",
                "action": () => PreviewHooks.copyText(table, menu.copiedNotice)
            });
        return rows;
    }

    function selectAllRow(host) {
        return {
            "label": I18n.tr("Select all", "menu entry selecting every item in the folder"),
            "icon": "select_all",
            "shortcut": "Ctrl+A",
            "action": () => host.selectAll()
        };
    }

    Repeater {
        model: menu.entries

        Item {
            id: slot

            required property var modelData

            readonly property bool separator: modelData.separator === true

            width: parent?.width ?? 0
            height: separator ? Style.menuDividerHeight : menuItem.implicitHeight

            DMenuDivider {
                visible: slot.separator
            }

            DMenuItem {
                id: menuItem

                anchors.fill: parent
                visible: !slot.separator
                text: slot.modelData.label ?? ""
                iconName: slot.modelData.icon ?? ""
                shortcutText: slot.modelData.shortcut ?? ""
                onClicked: {
                    menu.close();
                    slot.modelData.action();
                }
            }
        }
    }
}

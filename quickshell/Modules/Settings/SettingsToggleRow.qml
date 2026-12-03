import qs.Common
import qs.DCommon.Settings as DSettings

DSettings.SettingsToggleRow {
    checked: settingKey !== "" && SettingsData[settingKey] === true
    onToggled: checked => {
        if (settingKey !== "")
            SettingsData[settingKey] = checked;
    }
}

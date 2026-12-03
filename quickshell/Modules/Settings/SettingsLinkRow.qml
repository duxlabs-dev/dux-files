import qs.Services
import qs.DCommon.Settings as DSettings

DSettings.SettingsLinkRow {
    opener: url => DuxFilesService.openUri(url)
}

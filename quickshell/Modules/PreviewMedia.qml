pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtMultimedia
import qs.Common
import qs.DCommon.Widgets
import "../Common/PreviewView.js" as PreviewView

Item {
    id: root

    property url source: ""
    property bool isAudio: false
    property string title: ""
    property real volume: 0.8
    property bool muted: false
    property bool autoPlay: true

    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property int duration: player.duration
    readonly property int position: player.position
    readonly property bool failed: player.error !== MediaPlayer.NoError
    readonly property string errorText: player.errorString

    signal volumeEdited(real nextVolume)
    signal mutedEdited(bool nextMuted)

    function togglePlay() {
        if (player.playbackState === MediaPlayer.PlayingState)
            player.pause();
        else
            player.play();
    }

    function seekBy(deltaMs) {
        if (player.duration <= 0)
            return;
        const next = Math.max(0, Math.min(player.duration, player.position + deltaMs));
        player.position = next;
    }

    function stopPlayback() {
        player.stop();
    }

    function pausePlayback() {
        if (player.playbackState === MediaPlayer.PlayingState)
            player.pause();
    }

    onSourceChanged: {
        if (String(source) === "") {
            player.stop();
            return;
        }
        player.source = source;
        if (autoPlay)
            player.play();
    }

    Component.onDestruction: player.stop()

    AudioOutput {
        id: audioOut

        volume: root.volume
        muted: root.muted
    }

    MediaPlayer {
        id: player

        audioOutput: audioOut
        videoOutput: root.isAudio ? null : videoOut
    }

    Item {
        id: stage

        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: transport.top
        anchors.bottomMargin: Theme.spacingM

        VideoOutput {
            id: videoOut

            anchors.fill: parent
            visible: !root.isAudio
            fillMode: VideoOutput.PreserveAspectFit
        }

        Column {
            anchors.centerIn: parent
            visible: root.isAudio
            spacing: Theme.spacingM

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: root.height < 220 ? 56 : 96
                height: width
                radius: Theme.cornerRadiusXL
                color: Theme.surfaceContainerHigh

                DIcon {
                    anchors.centerIn: parent
                    name: root.playing ? "graphic_eq" : "music_note"
                    size: root.height < 220 ? 28 : 48
                    color: Theme.primary
                }
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(480, root.width - Theme.spacingXL * 2)
                text: root.title
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Theme.fontWeightMedium
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideMiddle
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            onClicked: root.togglePlay()
        }
    }

    RowLayout {
        id: transport

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Theme.spacingS

        DActionButton {
            iconName: root.playing ? "pause" : "play_arrow"
            tooltipText: root.playing ? I18n.tr("Pause", "tooltip on the preview media play/pause button") : I18n.tr("Play", "tooltip on the preview media play/pause button")
            onClicked: root.togglePlay()
        }

        StyledText {
            text: PreviewView.formatTime(root.position)
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            font.family: Theme.defaultMonoFontFamily
        }

        DSlider {
            id: seekSlider

            Layout.fillWidth: true
            minimum: 0
            maximum: Math.max(1, root.duration)
            showValue: false
            enabled: root.duration > 0
            onSliderDragFinished: finalValue => {
                player.position = finalValue;
            }
            onSliderValueChanged: newValue => {
                if (!isDragging && Math.abs(newValue - root.position) > 500)
                    player.position = newValue;
            }

            Binding on value {
                when: !seekSlider.isDragging
                value: root.position
            }
        }

        StyledText {
            text: PreviewView.formatTime(root.duration)
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
            font.family: Theme.defaultMonoFontFamily
        }

        DActionButton {
            iconName: root.muted || root.volume <= 0 ? "volume_off" : "volume_up"
            tooltipText: root.muted ? I18n.tr("Unmute", "tooltip on the preview media mute button") : I18n.tr("Mute", "tooltip on the preview media mute button")
            onClicked: root.mutedEdited(!root.muted)
        }

        DSlider {
            visible: root.width >= 380
            Layout.preferredWidth: 96
            minimum: 0
            maximum: 100
            value: Math.round(root.volume * 100)
            showValue: false
            onSliderValueChanged: newValue => {
                root.volumeEdited(newValue / 100);
            }
        }
    }
}

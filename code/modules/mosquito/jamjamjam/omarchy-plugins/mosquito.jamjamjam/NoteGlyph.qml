import QtQuick
import qs.Commons

Item {
    id: root

    property color color: Color.urgent

    implicitWidth: 18
    implicitHeight: 18

    readonly property real unit: Math.min(width, height)
    readonly property real prong: Math.max(1, root.unit * 0.115)
    readonly property real spread: root.unit * 0.175
    readonly property real bridgeTop: root.height / 2 + root.unit * 0.06
    readonly property real crownTop: root.height / 2 - root.unit * 0.4

    Rectangle {
        x: root.width / 2 - root.spread - root.prong / 2
        y: root.crownTop
        width: root.prong
        height: root.bridgeTop + root.prong - root.crownTop
        radius: root.prong / 2
        color: root.color
    }

    Rectangle {
        x: root.width / 2 + root.spread - root.prong / 2
        y: root.crownTop
        width: root.prong
        height: root.bridgeTop + root.prong - root.crownTop
        radius: root.prong / 2
        color: root.color
    }

    Rectangle {
        x: root.width / 2 - root.spread - root.prong / 2
        y: root.bridgeTop
        width: root.spread * 2 + root.prong
        height: root.prong
        radius: root.prong / 2
        color: root.color
    }

    Rectangle {
        x: root.width / 2 - root.prong / 2
        y: root.bridgeTop
        width: root.prong
        height: root.height / 2 + root.unit * 0.4 - root.bridgeTop
        radius: root.prong / 2
        color: root.color
    }
}
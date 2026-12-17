import QtQuick

// Text in irori's font and type scale. size: "xs" / "sm" / "md" / "lg" / "xl" / "display".
Text {
  required property var t
  property string size: "md"
  property bool dim: false
  property bool bold: false
  font.family: t.font
  font.pixelSize: size === "xs" ? t.textXs : size === "sm" ? t.textSm : size === "lg" ? t.textLg
    : size === "xl" ? t.textXl : size === "display" ? t.textDisplay : t.textMd
  font.weight: bold ? Font.DemiBold : Font.Normal
  color: dim ? t.fgDim : t.fg
}

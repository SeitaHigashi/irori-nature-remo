import QtQuick

// A Material Design Icons glyph from the Nerd Font, by code point. size: "sm" / "md" / "lg" / "xl".
Text {
  required property var t
  property int code
  property string size: "md"
  text: String.fromCodePoint(code)
  font.family: t.mono
  font.pixelSize: size === "sm" ? t.iconSm : size === "lg" ? t.iconLg : size === "xl" ? t.iconXl : t.iconMd
  color: t.fg
}

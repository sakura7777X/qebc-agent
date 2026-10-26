//go:build windows

package main

import (
	"github.com/lxn/walk"
	"qenc.local/public/internal/wingui"
)

func main() {
	if wingui.Run(false) != nil {
		walk.MsgBox(nil, "QENC", "无法启动解密窗口。", walk.MsgBoxIconError)
	}
}

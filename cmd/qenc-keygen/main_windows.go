//go:build windows

package main

import (
	"github.com/lxn/walk"
	"qenc.local/public/internal/wingui"
)

func main() {
	if wingui.Run(true) != nil {
		walk.MsgBox(nil, "QENC", "无法启动密钥生成窗口。", walk.MsgBoxIconError)
	}
}

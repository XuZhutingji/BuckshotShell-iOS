extends CanvasLayer
## S0 placeholder only. S2 design: transparent touch layer translating
## taps/drags into the mouse/keyboard events the original UI expects,
## with large hit areas inside the 956x440 safe area (left/right 62,
## bottom 20). Currently draws nothing and intercepts nothing.
var enabled := false

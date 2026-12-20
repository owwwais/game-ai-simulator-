extends Node
## Autoload "GameState": owns all run state (resources, flags, chapter).
## Stub created in T01. Full implementation lands in T02.
##
## Logic must stay UI-agnostic. UI listens to signals and never mutates state directly.

signal state_reset

; extends

; Clock labels use the planning color; their timestamps keep their own color.
(drawer (contents (expr) @org.plan (#eq? @org.plan "CLOCK:")))
(paragraph . (expr) @org.plan (#eq? @org.plan "CLOCK:"))

; Directive values and titles can be styled separately from directive names.
((directive value: (value) @org.directive.value)
 (#set! priority 101))
((directive name: (expr) @_org_directive_name value: (value) @org.directive.title)
 (#lua-match? @_org_directive_name "^[Tt][Ii][Tt][Ll][Ee]$")
 (#set! priority 102))

; Keep priority badge backgrounds above other line decorations.
((item priority: (priority) @org.priority.highest)
 (#org-is-valid-priority? @org.priority.highest "highest")
 (#set! priority 4098))
((item priority: (priority) @org.priority.high)
 (#org-is-valid-priority? @org.priority.high "high")
 (#set! priority 4098))
((item priority: (priority) @org.priority.default)
 (#org-is-valid-priority? @org.priority.default "default")
 (#set! priority 4098))
((item priority: (priority) @org.priority.low)
 (#org-is-valid-priority? @org.priority.low "low")
 (#set! priority 4098))
((item priority: (priority) @org.priority.lowest)
 (#org-is-valid-priority? @org.priority.lowest "lowest")
 (#set! priority 4098))

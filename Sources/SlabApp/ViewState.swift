import SwiftUI

// Use the State property wrapper even when the SDK also declares a State macro.
// The standalone Command Line Tools ship without the SwiftUIMacros plugin.
// CI fails when Sources use the macro (.github/workflows/ci.yml).
// The property wrapper evaluates its initial value every time the view is created,
// so keep initial values cheap.
typealias ViewState<Value> = SwiftUI.State<Value>

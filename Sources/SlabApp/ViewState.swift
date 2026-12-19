import SwiftUI

// Use the State property wrapper even when the SDK also declares a State macro.
// The standalone Command Line Tools ship without the SwiftUIMacros plugin.
typealias ViewState<Value> = SwiftUI.State<Value>

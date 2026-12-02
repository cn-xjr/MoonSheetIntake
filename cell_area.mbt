///|
priv struct CellArea {
  left : Int32
  top : Int32
  right : Int32
  bottom : Int32
}

///|
fn parse_area(reference : String) -> CellArea raise {
  let (first, last) = match reference.split(":").to_array() {
    [one] => (one.to_owned(), one.to_owned())
    [lo, hi] => (lo.to_owned(), hi.to_owned())
    _ => raise InvalidTemplate("Malformed range " + reference)
  }
  let (left, top) = bounds(first)
  let (right, bottom) = bounds(last)
  guard left <= right && top <= bottom else {
    raise InvalidTemplate("Reversed range " + reference)
  }
  { left, top, right, bottom, }
}

///|
fn CellArea::contains(self : CellArea, column : Int32, row : Int32) -> Bool {
  self.left <= column &&
  column <= self.right &&
  self.top <= row &&
  row <= self.bottom
}

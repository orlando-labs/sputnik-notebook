xs = [1, 9, 2]
m = {:a: 1, :b: 2}
raise ValueError("Array multi-index") unless xs[0, 2, ?6] == (1, 2, null)
raise ValueError("Map multi-index") unless m[:a, :b, ?:c] == (1, 2, null)
span = 0...2
raise ValueError("Range as an index value") unless xs[span] == [1, 9]
raise ValueError("Range in a multi-index") unless xs[0, 2..0:-2] == (1, [2, 1])
42

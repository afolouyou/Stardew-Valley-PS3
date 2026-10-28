## Platform-neutral fixed-step clock. Render cadence never advances simulation
## directly: callers feed elapsed wall time and run the returned step count.

type
  FixedStepper* = object
    stepSeconds*: float64
    maxFrameSeconds*: float64
    accumulator*: float64
    simulatedSteps*: int64

proc initFixedStepper*(stepSeconds = 1.0 / 60.0,
                       maxFrameSeconds = 0.25): FixedStepper =
  doAssert stepSeconds > 0.0
  doAssert maxFrameSeconds >= stepSeconds
  FixedStepper(stepSeconds: stepSeconds, maxFrameSeconds: maxFrameSeconds)

proc advance*(stepper: var FixedStepper, wallDeltaSeconds: float64): int =
  ## Adds one frame's wall-clock time and returns the fixed simulation steps
  ## due. Negative deltas are ignored; large pauses are clamped deliberately.
  let clamped = min(max(wallDeltaSeconds, 0.0), stepper.maxFrameSeconds)
  stepper.accumulator += clamped
  result = int(stepper.accumulator / stepper.stepSeconds)
  stepper.accumulator -= float64(result) * stepper.stepSeconds
  stepper.simulatedSteps += int64(result)

proc simulatedSeconds*(stepper: FixedStepper): float64 =
  ## Derived from a tick count so equal simulations remain equal regardless of
  ## how their presentation-frame deltas were grouped.
  float64(stepper.simulatedSteps) * stepper.stepSeconds

proc reset*(stepper: var FixedStepper) =
  stepper.accumulator = 0.0
  stepper.simulatedSteps = 0

import Observation
import Testing
import ZenithFoundation

@Suite("Observation subscription")
@MainActor
struct ObservationSubscriptionTests {
    @Observable @MainActor
    final class Model {
        var number = 0
        var text = ""
        var other = 0
    }

    @MainActor
    final class Log {
        var values: [Int] = []
        var count = 0
    }

    /// Long enough for the observation's job and the delivery job behind it.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(30))
    }

    @Test("A change arrives later, not inside the mutating call")
    func later() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ model.number }, onChange: { log.values.append($0) })
        await settle()
        #expect(log.values.isEmpty)

        model.number = 1
        #expect(log.values.isEmpty)
        await settle()
        #expect(log.values == [1])

        model.number = 2
        await settle()
        #expect(log.values == [1, 2])
        subscription.cancel()
    }

    @Test("A change right after subscribing is delivered")
    func rightAfterSubscribing() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ model.number }, onChange: { log.values.append($0) })
        model.number = 5
        await settle()
        #expect(log.values == [5])
        subscription.cancel()
    }

    @Test("emitInitial calls onChange inside observe")
    func emitInitial() async {
        let model = Model(), log = Log()
        model.number = 3
        let subscription = ObservationSubscription.observe(emitInitial: true, { model.number }, onChange: { log.values.append($0) })
        #expect(log.values == [3])
        await settle()
        #expect(log.values == [3])
        subscription.cancel()
    }

    @Test("A change made by the initial call is delivered")
    func changeDuringInitial() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe(emitInitial: true, { model.number }, onChange: {
            log.values.append($0)
            if $0 == 0 { model.number = 1 }
        })
        await settle()
        #expect(log.values == [0, 1])
        subscription.cancel()
    }

    @Test("Changes of one turn are delivered once, with the latest value; equal values are skipped")
    func coalescingAndEquality() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ model.number }, onChange: { log.values.append($0) })
        await settle()
        model.number = 1
        model.number = 2
        model.number = 3
        await settle()
        #expect(log.values == [3])

        model.number = 4
        model.number = 3
        await settle()
        #expect(log.values == [3], "back to the value delivered last")
        subscription.cancel()
    }

    @Test("A derived value is delivered only when it differs")
    func derived() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ model.number / 10 }, onChange: { log.values.append($0) })
        await settle()
        model.number = 5
        await settle()
        #expect(log.values.isEmpty)
        model.number = 15
        await settle()
        #expect(log.values == [1])
        subscription.cancel()
    }

    @Test("Nothing arrives after cancel, also when a change is already on its way")
    func cancel() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ model.number }, onChange: { log.values.append($0) })
        await settle()
        model.number = 1
        subscription.cancel()
        subscription.cancel()
        model.number = 2
        await settle()
        #expect(log.values.isEmpty)
    }

    @Test("onChange may cancel its own subscription")
    func cancelFromOnChange() async {
        let model = Model(), log = Log()
        var subscription: ObservationSubscription?
        subscription = ObservationSubscription.observe({ model.number }, onChange: {
            log.values.append($0)
            subscription?.cancel()
        })
        model.number = 1
        await settle()
        model.number = 2
        await settle()
        #expect(log.values == [1])
    }

    @Test("Releasing the subscription ends it and frees the observed object")
    func release() async {
        let log = Log()
        var model: Model? = Model()
        weak let observed = model
        var subscription: ObservationSubscription? = ObservationSubscription.observe(
            { [model] in model!.number }, onChange: { log.values.append($0) })
        weak let released = subscription
        await settle()
        model?.number = 1
        await settle()
        #expect(log.values == [1])

        subscription = nil
        model?.number = 2
        model = nil
        await settle()
        #expect(subscription == nil && released == nil)
        #expect(observed == nil)
        #expect(log.values == [1])
    }

    @Test("Void form: any property read, once per turn, also right after subscribing")
    func voidForm() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({
            _ = model.number
            _ = model.text
        }, onChange: { log.count += 1 })
        model.text = "early"
        await settle()
        #expect(log.count == 1)

        model.number = 1
        model.text = "both"
        #expect(log.count == 1)
        await settle()
        #expect(log.count == 2)

        model.other = 1
        await settle()
        #expect(log.count == 2)

        model.number = 2
        subscription.cancel()
        await settle()
        #expect(log.count == 2)
    }

    @Test("Void form: no call without a change")
    func voidFormQuiet() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ _ = model.number }, onChange: { log.count += 1 })
        await settle()
        #expect(log.count == 0)
        subscription.cancel()
    }

    @Test("What onChange reads is not observed")
    func readsInOnChange() async {
        let model = Model(), log = Log()
        let subscription = ObservationSubscription.observe({ _ = model.number }, onChange: {
            _ = model.other
            log.count += 1
        })
        await settle()
        model.number = 1
        await settle()
        model.other = 1
        await settle()
        #expect(log.count == 1)
        subscription.cancel()
    }
}

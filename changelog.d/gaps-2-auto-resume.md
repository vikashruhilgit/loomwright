<!-- bump: patch -->
An answered lane no longer waits for another lane's question, and a refused delivery is recorded once
The `answer` trigger was held for every lane while any lane had a question open. It starts only lanes, never a coordinator, so it now skips just the lane that asks. A kept answer that cannot be delivered is tried again on every scan; the same refusal is now one Progress line and one notification, until its reason or the answer changes.

import Base

type Charge is Data:
  Charge{finished: Nat, cost: Nat}

def Charges() -> Data:
  List<&2, Charge>

type Limit is Data:
  Unlimited{}
  Invalid{}
  Limited{budget: Nat, charges: Charges()}

def configured.value(+raw: String, parsed: Maybe<&2, U32>) -> Limit:
  match parsed:
    case Some{+n}:
      Bool.pick(Limit, Bool.not(U32.is_zero(n)) && String.eq(raw, U32.show(n)),
        Limited{U32.to_nat(n), []}, Invalid{})
    case None{}:
      Invalid{}

def configured(r: Result<&1, &1, U32 & String, String>) -> Limit:
  match r:
    case Done{+raw}:
      configured.value(raw, U32.read(raw))
    case Fail{e}:
      (code, _) = e
      Bool.pick(Limit, U32.is_eq(code, 2), Unlimited{}, Invalid{})

def window_ms() -> Nat:
  600000n

def left(now: Nat, finished: Nat) -> Nat:
  Nat.sub(window_ms(), Nat.sub(now, finished))

def active.keep(live: Nat, h: Charge, later: Charges()) -> Charges():
  match live:
    case 0n:
      later
    case 1n+n:
      h <> later

def active(+now: Nat, charges: Charges()) -> Charges():
  match charges:
    case Nil{}:
      []
    case Charge{+finished, cost} <> rest:
      active.keep(left(now, finished), Charge{finished, cost}, active(now, rest))

def spent(charges: Charges()) -> Nat:
  match charges:
    case Nil{}:
      0n
    case Charge{finished, cost} <> rest:
      Nat.add(cost, spent(rest))

# Newest first: this charge and every older one must expire before it fits.
def wait_ms(charges: Charges(), +available: Nat, +now: Nat) -> Nat:
  match charges:
    case Nil{}:
      0n
    case Charge{finished, +cost} <> rest:
      Bool.pick(Nat, Nat.is_gt(cost, available), left(now, finished),
        wait_ms(rest, Nat.sub(available, cost), now))

def wait_seconds(ms: Nat) -> U32:
  U32.from_nat(Nat.div(Nat.add(999n, ms), 1000n))

type Refusal is Data:
  TooLarge{}
  LoginWait{seconds: U32}

def refusal(oversized: Bool, charges: Charges(), available: Nat, now: Nat) -> Refusal:
  match oversized:
    case True{}:
      TooLarge{}
    case False{}:
      LoginWait{wait_seconds(wait_ms(charges, available, now))}

type Reservation<-A: Type> is Type:
  Refused{why: Refusal}
  Reserved{plan: A, charges: Charges()}

def admit.if(-A: Type, over: Bool, plan: A, charges: Charges(),
  wait: Unit -> Refusal) -> Reservation<A>:
  match over:
    case False{}:
      Reserved{plan, charges}
    case True{}:
      Refused{wait(Unit{})}

def admit(-A: Type, +cost: Nat, +budget: Nat, now: Nat, +charges: Charges(),
  plan: A) -> Reservation<A>:
  admit.if(A, Nat.is_gt(Nat.add(cost, spent(charges)), budget), plan, charges,
    _ => refusal(Nat.is_gt(cost, budget), charges, Nat.sub(budget, cost), now))

def reserve(-A: Type, cost: Nat, budget: Nat, +now: Nat, charges: Charges(),
  plan: A) -> Reservation<A>:
  admit(A, cost, budget, now, active(now, charges), plan)

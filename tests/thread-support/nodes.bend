# Synthetic messages used by both ordering implementations.
import Base

type Node is Data:
  Node{uid: U32, time: U32, id: String, replies: List<&2, String>, refs: List<&2, String>, label: U32}

type Placed is Data:
  Placed{node: Node, parent: String}

def node_id(n: Node) -> String:
  Node{uid, time, id, replies, refs, label} = n
  id

def node_uid(n: Node) -> U32:
  Node{uid, time, id, replies, refs, label} = n
  uid

def node_time(n: Node) -> U32:
  Node{uid, time, id, replies, refs, label} = n
  time

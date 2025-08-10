class Universe
  def include?(_)
    true
  end
end

def public_id(id)
  id & 0xFFFF
end

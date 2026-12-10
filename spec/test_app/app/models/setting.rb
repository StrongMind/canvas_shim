# The parts of Canvas's Setting the shim uses.
class Setting < ActiveRecord::Base
  def self.set(name, value)
    s = Setting.where(name: name).first_or_initialize
    s.value = value.try(:to_s)
    s.save!
  end
end

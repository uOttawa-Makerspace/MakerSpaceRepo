# frozen_string_literal: true

module MutationCheck
  # ViewComponent renders a copy of a component's call method, made when it compiles the component (view_component 4,
  # template.rb, InlineCall), so a changed call would never run and every mutant of one would survive whatever the
  # specs check. config/mutant_hooks.rb compiles the component again after mutant has put a mutant in.
  module ComponentCalls
    CALL = /\Acall(_|\z)/

    # `subject` is mutant's subject name ("BadgeComponent#call"); anything but a component's call method is left alone.
    def self.recompile(subject)
      name, method = subject.split("#", 2)
      return unless method&.match?(CALL)

      component = name.safe_constantize
      return unless component.is_a?(Class) && component <= ViewComponent::Base

      [ component, *component.descendants ].each { |each| each.__vc_compile(force: true) if each.__vc_compiled? }
    end
  end
end

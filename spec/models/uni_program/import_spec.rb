# frozen_string_literal: true

require "rails_helper"

RSpec.describe UniProgram::Import do
  let(:header) { "program,level,faculty,department" }

  def csv(*rows) = ([header] + rows).join("\n")

  def import(*rows, **options) = described_class.new(csv(*rows), **options).run

  def state
    UniProgram.unscoped.order(:program, :level, :faculty, :department).pluck(:program, :level, :faculty, :department, 
:active)
  end

  before do
    create(:uni_program, program: "Computer Science", level: "Bachelor's", faculty: "Engineering", department: "Old")
  end

  describe "#run" do
    describe "result" do
      it "counts every row found, including a repeated one, and what was added, updated, restored and retired" do
        create(:uni_program, program: "Chemistry", level: "Bachelor's", faculty: "Engineering", department: "Chem")
        create(:uni_program, program: "Biology", level: "Bachelor's", faculty: "Engineering", department: "Bio", 
active: false)
        create(:uni_program, program: "Maths", level: "Bachelor's", faculty: "Engineering", department: "Math")

        result = import("Computer Science,Bachelor's,Engineering,EECS",
                        "Computer Science,Bachelor's,Engineering,EECS",
                        "Biology,Bachelor's,Engineering,Life",
                        "Maths,Bachelor's,Engineering,Math",
                        "Physics,Bachelor's,Engineering,Phys")

        expect(result.to_h).to eq(found: 5, added: 1, updated: 1, restored: 1, retired: 1)
      end

      it "returns a Result" do
        expect(import("Computer Science,Bachelor's,Engineering,Old")).to be_a(described_class::Result)
      end
    end

    describe "which programs it retires, restores or leaves alone" do
      it "retires only the active programs the file no longer lists" do
        create(:uni_program, program: "Chemistry", level: "Bachelor's", faculty: "Engineering", department: "Chem")
        create(:uni_program, program: "Biology", level: "Bachelor's", faculty: "Engineering", department: "Bio", 
active: false)

        import("Computer Science,Bachelor's,Engineering,Old")

        expect(state).to eq([["Biology", "Bachelor's", "Engineering", "Bio", false],
                             ["Chemistry", "Bachelor's", "Engineering", "Chem", false],
                             ["Computer Science", "Bachelor's", "Engineering", "Old", true]])
      end

      it "matches a program on program, level and faculty together" do
        create(:uni_program, program: "Computer Science", level: "Doctorate", faculty: "Engineering", 
department: "Other")
        create(:uni_program, program: "Computer Science", level: "Bachelor's", faculty: "Science", department: "Other")

        result = import("Computer Science,Bachelor's,Engineering,Old")

        expect(result.retired).to eq(2)
        expect(UniProgram.active.pluck(:level, :faculty)).to eq([["Bachelor's", "Engineering"]])
      end

      it "updates the department of the listed program only, leaving other levels and faculties alone" do
        create(:uni_program, program: "Computer Science", level: "Doctorate", faculty: "Engineering", 
department: "Other")

        result = import("Computer Science,Bachelor's,Engineering,EECS", "Computer Science,Doctorate,Engineering,Other")

        expect(result.updated).to eq(1)
        expect(UniProgram.active.order(:level).pluck(:level, 
:department)).to eq([["Bachelor's", "EECS"], ["Doctorate", "Other"]])
      end

      it "does not touch an inactive row when the same program is active" do
        create(:uni_program, program: "Computer Science", level: "Bachelor's", faculty: "Engineering", 
department: "Gone", active: false)

        import("Computer Science,Bachelor's,Engineering,EECS")

        expect(state).to contain_exactly(["Computer Science", "Bachelor's", "Engineering", "EECS", true],
                                         ["Computer Science", "Bachelor's", "Engineering", "Gone", false])
      end

      it "restores one inactive row with the department of the file and leaves other inactive rows inactive" do
        UniProgram.delete_all
        2.times do |i|
          create(:uni_program, program: "Physics", level: "Master's", faculty: "Engineering", department: "Old #{i}", 
active: false)
        end
        create(:uni_program, program: "Physics", level: "Doctorate", faculty: "Engineering", department: "Keep", 
active: false)

        result = import("Physics,Master's,Engineering,Phys")

        expect(result.to_h).to include(restored: 1, added: 0, retired: 0)
        expect(UniProgram.active.pluck(:program, :level, :department)).to eq([["Physics", "Master's", "Phys"]])
        expect(UniProgram.unscoped.where(active: false).count).to eq(2)
        expect(UniProgram.unscoped.where(level: "Doctorate").pluck(:active)).to eq([false])
      end

      it "counts a program listed twice once even with two departments, keeping the first" do
        result = import("Physics,Master's,Engineering,Phys", "Physics,Master's,Engineering,Other")

        expect(result.to_h).to include(found: 2, added: 1, updated: 0)
        expect(UniProgram.active.where(program: "Physics").pluck(:department)).to eq(["Phys"])
      end

      it "counts only the active row of a retired program that also has an inactive row" do
        create(:uni_program, program: "Chemistry", level: "Bachelor's", faculty: "Engineering", department: "Chem")
        create(:uni_program, program: "Chemistry", level: "Bachelor's", faculty: "Engineering", department: "Chem", 
active: false)

        result = import("Computer Science,Bachelor's,Engineering,Old")

        expect(result.retired).to eq(1)
        expect(UniProgram.active.pluck(:program)).to eq(["Computer Science"])
      end

      it "adds a program that no row has, with all four columns" do
        import("Physics,Master's,Engineering,Phys")

        expect(UniProgram.active.where(program: "Physics").pluck(:program, :level, :faculty, :department))
          .to eq([["Physics", "Master's", "Engineering", "Phys"]])
      end

      it "changes nothing when a listed program already has the department of the file" do
        before = UniProgram.unscoped.order(:program, :level, :faculty).map(&:attributes)

        result = import("Computer Science,Bachelor's,Engineering,Old")

        expect(result.to_h).to eq(found: 1, added: 0, updated: 0, restored: 0, retired: 0)
        expect(UniProgram.unscoped.order(:program, :level, :faculty).map(&:attributes)).to eq(before)
      end

      it "holds a lock that keeps a second import out of the table while it applies" do
        modes = nil
        allow(UniProgram).to receive(:create!).and_wrap_original do |original, *args|
          modes = UniProgram.connection.select_values(
            "SELECT mode FROM pg_locks WHERE pid = pg_backend_pid() AND relation = 'uni_programs'::regclass"
          )
          original.call(*args)
        end

        import("Physics,Master's,Engineering,Phys")

        expect(modes).to include("ShareRowExclusiveLock")
      end

      it "never touches the reference row without a faculty" do
        create(:uni_program, faculty: "", program: "Not listed")

        import("Computer Science,Bachelor's,Engineering,Old")

        expect(UniProgram.unscoped.where(faculty: "").pluck(:program, :active)).to eq([["Not listed", true]])
      end

      it "makes no change when the file is rejected" do
        expect { import("Computer Science,Bachelor's,Engineering,EECS", "Magic,Master's,Wizardry,Magic") }
          .to raise_error(described_class::Invalid)

        expect(state).to eq([["Computer Science", "Bachelor's", "Engineering", "Old", true]])
      end
    end

    describe "new faculties" do
      it "rejects an unknown faculty by default, naming it and the line" do
        expect { import("Magic,Master's,Wizardry,Magic") }
          .to raise_error(described_class::Invalid, "Unknown faculty Wizardry at line number 2.")
      end

      it "accepts an unknown faculty when allowed" do
        import("Magic,Master's,Wizardry,Magic", allow_new_faculties: true)

        expect(UniProgram.active.pluck(:faculty)).to include("Wizardry")
      end

      it "checks every row, not only the first" do
        expect { import("Computer Science,Bachelor's,Engineering,Old", "Magic,Master's,Wizardry,Magic") }
          .to raise_error(described_class::Invalid, "Unknown faculty Wizardry at line number 3.")
      end
    end

    describe "the file" do
      it "names a value that is empty by line and column, for each column" do
        { "program" => ",Master's,Engineering,Phys", "level" => "Physics,,Engineering,Phys",
          "faculty" => "Physics,Master's,,Phys", "department" => "Physics,Master's,Engineering," }.each do |column, row|
          expect { import("Computer Science,Bachelor's,Engineering,Old", row) }
            .to raise_error(described_class::Invalid, "Error at line number 3, column #{column} is empty.")
        end
      end

      it "counts a value of only spaces as empty" do
        expect { import("Physics,   ,Engineering,Phys") }
          .to raise_error(described_class::Invalid, "Error at line number 2, column level is empty.")
      end

      it "rejects a header that differs, showing both" do
        expect { described_class.new("program,faculty\nPhysics,Engineering") }
          .to raise_error(described_class::Invalid, 
"Wrong header, expecting program, level, faculty, department but found program, faculty.")
      end

      it "rejects text that is not valid csv, naming the line" do
        expect { described_class.new(csv("Physics,Master's,Engineering,Phys", "\"Chemistry,Master's")) }
          .to raise_error(described_class::Invalid, "The file is not a valid CSV file (line 3).")
      end

      it "rejects bytes that are not UTF-8 text, naming the line, and changes nothing" do
        expect do
 described_class.new(csv("Physics,Master's,Engineering,Phys", "Chimie \xE9,Master's,Engineering,Chem".b)) end
          .to raise_error(described_class::Invalid, "The file is not a valid CSV file (line 3).")
        expect(state).to eq([["Computer Science", "Bachelor's", "Engineering", "Old", true]])
      end

      it "reads a file given as binary bytes as UTF-8" do
        import("B.A. spécialisé,Bachelor's,Engineering,Old".b)

        expect(UniProgram.active.pluck(:program)).to include("B.A. spécialisé")
      end

      it "squishes spaces inside and around values" do
        import("  Applied   Physics , Master's ,Engineering,  Phys ")

        expect(UniProgram.active.where(program: "Applied Physics").pluck(:level, 
:department)).to eq([["Master's", "Phys"]])
      end

      it "does not change the string it was given" do
        body = csv("Physics,Master's,Engineering,Phys").b

        described_class.new(body)

        expect(body.encoding).to eq(Encoding::BINARY)
      end
    end

  end
end
